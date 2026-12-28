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
    language: u8,
    detected: &mut u8,
) -> *mut c_char {
    let result = std::panic::catch_unwind(std::panic::AssertUnwindSafe(|| {
        let langs: &[&str] = match language {
            1 => &["km"],
            2 => &["en"],
            _ => &[],
        };
        let mut pieces = Transcription::new(
            model,
            unsafe { std::slice::from_raw_parts(pcm, n) },
            langs,
            DEFAULT_BEAM,
        );
        let mut text = String::new();
        let mut khmer = 0.;
        let mut english = 0.;
        while let Some(words) = pieces.next() {
            let duration = if pieces.lang() == "km" {
                &mut khmer
            } else {
                &mut english
            };
            for word in words {
                *duration += word.end - word.start;
                if !word.join && !text.is_empty() {
                    text.push(' ');
                }
                text.push_str(&word.text);
            }
        }
        // The Khmer decoder also emits English words. A Latin-only result
        // should still use English formatting and vocabulary downstream.
        let has_khmer = text.chars().any(|c| ('\u{1780}'..='\u{17ff}').contains(&c));
        let detected = if has_khmer && khmer > english { 1 } else { 2 };
        (CString::new(text).ok(), detected)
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
