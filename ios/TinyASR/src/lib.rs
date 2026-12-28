//! The Swift actor owns one model and serializes all access to it.
use std::ffi::{CString, c_char};
use std::io::Read;
use tinyasr::{DEFAULT_BEAM, Files, Models, Transcription};

fn inflate(data: &[u8], size: usize) -> Option<Vec<u8>> {
    let mut bytes = Vec::with_capacity(size);
    flate2::read::GzDecoder::new(data)
        .take(size as u64 + 1)
        .read_to_end(&mut bytes)
        .ok()?;
    (bytes.len() == size).then_some(bytes)
}

fn load(asr: &[u8], vad: &[u8]) -> Option<Models> {
    let mut models = Models::load(Files {
        asr: &inflate(asr, 34_618_350)?,
        vad: &inflate(vad, 2_204_103)?,
    })
    .ok()?;
    models.set_threads(2);
    Some(models)
}

// SAFETY: all buffers are borrowed for the duration of the call only. Swift
// passes nonempty arrays and releases each returned pointer exactly once.
#[unsafe(no_mangle)]
unsafe extern "C" fn hex_asr_load(a: *const u8, n: usize, v: *const u8, m: usize) -> *mut Models {
    std::panic::catch_unwind(|| unsafe {
        load(
            std::slice::from_raw_parts(a, n),
            std::slice::from_raw_parts(v, m),
        )
    })
    .ok()
    .flatten()
    .map_or(std::ptr::null_mut(), |model| Box::into_raw(Box::new(model)))
}

#[unsafe(no_mangle)]
unsafe extern "C" fn hex_asr_free(model: *mut Models) {
    drop(unsafe { Box::from_raw(model) });
}

#[unsafe(no_mangle)]
unsafe extern "C" fn hex_asr_decode(
    model: &Models,
    pcm: *const f32,
    n: usize,
    detected: &mut u8,
) -> *mut c_char {
    let result = std::panic::catch_unwind(std::panic::AssertUnwindSafe(|| {
        let samples = unsafe { std::slice::from_raw_parts(pcm, n) };
        // Automatic picks a single winner per utterance, which can drop
        // speech in the other script. Decode both on the same time axis.
        let decode = |language| {
            Transcription::new(model, samples, &[language], DEFAULT_BEAM)
                .flatten()
                .collect::<Vec<_>>()
        };
        let words = decode("km");
        let english = decode("en");
        combine(words, english, Some((model, samples)))
    }));
    if let Ok((Some(text), lang)) = result {
        *detected = lang;
        text.into_raw()
    } else {
        std::ptr::null_mut()
    }
}

#[unsafe(no_mangle)]
unsafe extern "C" fn hex_asr_text_free(text: *mut c_char) {
    drop(unsafe { CString::from_raw(text) });
}

fn combine(
    mut words: Vec<tinyasr::Word>,
    english: Vec<tinyasr::Word>,
    recovery: Option<(&Models, &[f32])>,
) -> (Option<CString>, u8) {
    let is_khmer = |word: &tinyasr::Word| {
        word.text
            .chars()
            .any(|c| ('\u{1780}'..='\u{17ff}').contains(&c))
    };
    if !words.iter().any(is_khmer) {
        if !english.is_empty() {
            words = english;
        }
    } else {
        // Khmer's vocabulary also contains Latin words. Keep those and
        // fill uncovered spans only, allowing for timestamp jitter.
        let mut extra = Vec::new();
        for word in english {
            let i = words.partition_point(|w| w.start < word.start);
            let left = i == 0 || words[i - 1].end + 0.16 <= word.start;
            let right = i == words.len() || word.end + 0.16 <= words[i].start;
            if left && right {
                extra.push(word);
            }
        }
        // Long Khmer context can suppress a complete English phrase in
        // both passes. Retry uncovered intervals in isolation so the VAD
        // can still reject silence. Leave a margin around observed words.
        if let Some((model, samples)) = recovery {
            for pair in words.windows(2) {
                let start = pair[0].end + 0.24;
                let end = pair[1].start - 0.24;
                if end - start < 1.0 || extra.iter().any(|w| w.start >= start && w.start < end) {
                    continue;
                }
                let range = (start * 16000.) as usize..(end * 16000.) as usize;
                if let Some(clip) = samples.get(range) {
                    for mut word in Transcription::new(model, clip, &["en"], DEFAULT_BEAM).flatten()
                    {
                        word.start += start;
                        word.end += start;
                        extra.push(word);
                    }
                }
            }
        }
        words.extend(extra);
        words.sort_by(|a, b| a.start.total_cmp(&b.start));
    }
    let mut text = String::new();
    let mut balance = 0.0;
    let mut previous = false;
    for word in words {
        let khmer = is_khmer(&word);
        let duration = word.end - word.start;
        balance += if khmer { duration } else { -duration };
        if !text.is_empty() && (!word.join || (khmer && !previous)) {
            text.push(' ');
        }
        text.push_str(&word.text);
        previous = khmer;
    }
    let detected = if balance > 0.0 { 1 } else { 2 };
    (CString::new(text).ok(), detected)
}

use tinyasr::{Event, Session, Word};

struct Channel<'a> {
    session: Session<'a>,
    committed: Vec<Word>,
    partial: Vec<Word>,
}

impl<'a> Channel<'a> {
    fn new(model: &'a Models, language: &str) -> Self {
        Self {
            session: Session::new(model, &[language], Default::default()),
            committed: Vec::new(),
            partial: Vec::new(),
        }
    }

    fn push(&mut self, samples: &[f32]) -> Vec<Word> {
        for event in self.session.push(samples) {
            match event {
                Event::Commit(words) => {
                    self.committed.extend(words);
                    self.partial.clear();
                }
                Event::Replace(words) => {
                    self.committed = words;
                    self.partial.clear();
                }
                Event::Partial { mut open, tail } => {
                    open.extend(tail);
                    self.partial = open;
                }
                _ => {}
            }
        }
        self.committed
            .iter()
            .chain(&self.partial)
            .cloned()
            .collect()
    }
}

struct Stream<'a> {
    km: Channel<'a>,
    en: Channel<'a>,
}

// Swift's handle keeps the borrowed model alive and serializes pushes and teardown.
#[unsafe(no_mangle)]
unsafe extern "C" fn hex_asr_stream_new(model: &Models) -> *mut Stream<'_> {
    std::panic::catch_unwind(std::panic::AssertUnwindSafe(|| {
        Box::into_raw(Box::new(Stream {
            km: Channel::new(model, "km"),
            en: Channel::new(model, "en"),
        }))
    }))
    .unwrap_or(std::ptr::null_mut())
}

#[unsafe(no_mangle)]
unsafe extern "C" fn hex_asr_stream_push(
    stream: &mut Stream<'_>,
    pcm: *const f32,
    n: usize,
) -> *mut c_char {
    std::panic::catch_unwind(std::panic::AssertUnwindSafe(|| {
        let samples = unsafe { std::slice::from_raw_parts(pcm, n) };
        combine(stream.km.push(samples), stream.en.push(samples), None).0
    }))
    .ok()
    .flatten()
    .map_or(std::ptr::null_mut(), CString::into_raw)
}

#[unsafe(no_mangle)]
unsafe extern "C" fn hex_asr_stream_free(stream: *mut Stream<'_>) {
    drop(unsafe { Box::from_raw(stream) });
}
