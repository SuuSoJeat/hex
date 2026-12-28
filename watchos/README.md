# Hex keyboard for Apple Watch

Open **Hex** on the Watch and tap **Enable keyboard** in Hex Labs. Use the globe
to switch between English QWERTY and Khmerism without losing your draft. Tap
**Share** to choose a destination such as Messages. Closing the share sheet
keeps the text in Hex.

| English | Khmerism | Khmerism after coeng |
| :---: | :---: | :---: |
| ![English QWERTY](HEXWatchUITests/Goldens/english.png) | ![Khmerism keys](HEXWatchUITests/Goldens/khmerism.png) | ![Subscript consonants after ស្](HEXWatchUITests/Goldens/coeng.png) |

This is a [watch-only app](https://developer.apple.com/documentation/watchos-apps/creating-independent-watchos-apps).
[watchOS controls text entry](https://developer.apple.com/design/human-interface-guidelines/virtual-keyboards)
in other apps. You compose inside Hex and use the
[system share sheet](https://developer.apple.com/design/human-interface-guidelines/collaboration-and-sharing)
to send the text elsewhere. The iPhone app and keyboard extension install separately.

## Typing

- Touch a letter, slide to refine the choice, then lift. The top of the screen
  magnifies the selection. Slide off the keyboard and lift to cancel.
- Tap Shift for one character or double-tap to lock. Tap again to unlock.
  English starts sentences with a capital.
- Khmerism uses the [iPhone key map](../ios/docs/khmer-keyboards.md#khmerism)
  adapted from [Lyheng Phuoy’s design](../ios/docs/acknowledgements.md).
  Hold a key for its alternate, or use Shift to see all alternates. When the
  alternate is ready, the preview highlights it and Hex requests a haptic tap.
  For **ស្ថ**, type **ស** and the coeng **◌្**. Tap **ថ** where **◌ោ** was.
  Backspace once to see the coeng layer again. The dotted circles are display
  aids and never enter the draft.
- Use **123** and **#+=** for numbers and symbols. Space or Return brings back
  letters. Hold Delete to erase repeatedly.
- Turn the Digital Crown to move the cursor one input at a time, including
  within a Khmer syllable. Typing and Backspace act at that cursor.
- Tap the draft to review all lines, share or clear it. Hex keeps the draft
  in memory only. Closing the process discards it. The Labs preference stays
  on the Watch. To turn the keyboard off, open the empty draft and scroll to
  **Hex Labs**.

This first version supports direct typing. It doesn't use the iPhone's
prediction dictionaries, autocorrection, swipe decoder or dictation services.

## Build and test

Use Xcode 26 or newer with the watchOS platform and XcodeGen 2.46 or newer.
The deployment target is watchOS 11. From the repository root, run the following.

```sh
cd watchos
xcodegen generate
xcodebuild -project HEXWatch.xcodeproj -scheme HEXWatch -showdestinations
xcodebuild test -project HEXWatch.xcodeproj -scheme HEXWatch \
  -parallel-testing-enabled NO -destination 'id=<WATCH_SIMULATOR_UDID>'
```

Run **HEXWatch** on a Watch simulator or choose a development team and unique
bundle identifiers to run on hardware. **HEXWatchContainer** is Xcode's
packaging stub for archives. The iPhone app is built separately.

The tests use fixture text. The UI tests attach screenshots of the key layers
and the system share sheet to the Xcode test report. They never send a message.
For visual changes, review the **English**, **Khmerism** and **Coeng** attachments
from the 40 mm simulator and update the matching images in
[`HEXWatchUITests/Goldens`](HEXWatchUITests/Goldens/).
