# Changelog

## 1.10.0 — 31 December 2026

- **Preview a dictation in History** with Space or the eye button. Use ↑ and ↓ to browse, then Escape to return to the list. While searching, use ⌘Y so you can still type spaces.
- **Smoother long dictations**. Blablabla keeps the full transcript and animates only the end of the text. Turning subtitles off now skips that work entirely.
- **Faster History**. Moving through search results reuses the matches. Closing the window frees the list from memory.
- **Safer Clear All**. Changing the search or selection cancels the confirmation. Pressing ⌘Return can no longer erase your history.

## 1.9.2 — 19 December 2026

- **Safer pasting**: if the original app cannot regain focus, the text stays on the clipboard. Back-to-back pastes now restore the original clipboard.
- **More reliable dictation**: Blablabla retries when the microphone disconnects, limits audio buffering if recognition stalls and keeps interrupted text in History. Switching languages while a model loads no longer marks the wrong model ready.
- **Less work during long dictations**: subtitles render only the latest part of the text, and custom words and contact names are matched by length and initial.
- **History** now keeps the latest 2,000 entries even for short dictations. Opening the menu no longer decodes the whole history.

## 1.9.1 — 8 December 2026

- **A new menu bar icon**: the speech bubble of the app icon, filled, and as large as its neighbours. It no longer takes extra room on either side, especially beside the notch.
- **It moves while you dictate**: the three dots stretch into bars that bounce with your voice, then ripple while the text is being finished.

## 1.9.0 — 6 December 2026

- **Settings in tabs**: Dictation, Custom Words and General, as in macOS's own apps. Custom Words, which had a window of its own, is now a tab of Settings; the menu item still opens it directly. Settings opens in the middle of your screen.

- **Your apps' names, spelt right**: the names of the apps on your Mac that aren't ordinary words (Mimestream, Tailscale…) now count as custom words: one written slightly wrong is corrected. On by default, in Settings › Custom Words.
- **Names from Contacts**: a new option in Settings › Custom Words does the same with the people and companies in your contacts. Off by default; macOS asks for access when you turn it on, and the names never leave your Mac. Names that are ordinary words (Marc, Rose) are left out, so nothing common is ever turned into a name.

## 1.8.3 — 5 December 2026

- **Blablabla reopens after an update**: after "Install", the new version sometimes stayed closed and had to be opened by hand. It now reopens every time, from the update after this one (this one is still installed by the previous version).

## 1.8.2 — 5 December 2026

- **A warmer pill**: the bars glow again, over a soft lavender light that grows with your voice, while staying clear of the pill's edge.

## 1.8.1 — 5 December 2026

- **A calmer pill**: inside, only the bars move, on dark glass. The colourful glow now shines around the pill, faint while you're silent and brighter as your voice rises, instead of spilling to the pill's edge when you speak loudly.
- **A clearer subtitle**: the live text sits on the same dark glass as the pill, and each word fades in more gently, so the line glides instead of jumping.

## 1.8.0 — 4 December 2026

- **A livelier pill**: the scrolling waveform gives way to soft bars that bounce with your voice, over a glass lit by slowly drifting colours. They breathe while you're silent, lie down when you pause, and move smoothly at your display's rate.
- **New default shortcuts**: ⌃⇧Space starts a dictation and ⌃⌥⇧Space opens the history. If you were on the old defaults, you get the new ones; a shortcut you chose stays as it is.
- **The music pauses by default**: "Pause music while dictating" is now on, unless you turned it off. Blablabla asks macOS for permission to control Music or Spotify at a quiet moment (at launch, or when the player opens, never during a dictation), and the welcome window offers it as an optional step.

## 1.7.0 — 4 December 2026

- **Pause the music while dictating**: a new option in Settings › Dictation, off by default. Music and Spotify pause when a dictation starts and play again when it ends, only if Blablabla paused them. macOS asks once for permission when you turn it on.
- **The subtitle keeps up with your voice**: words now appear one by one as soon as they are recognised, instead of being typed out behind. Pressing ↩︎ mid-sentence no longer shows a subtitle lagging behind the pasted text.
- **A smoother waveform**: it now scrolls continuously at your display's rate, without the small hitches it had, and respects Low Power Mode.
- **Settings comes to the front, even over a terminal**: with some apps in front (Ghostty, for example), Settings could still open behind them.
- **Test builds are easy to tell apart**: Blablabla Dev, the build for testing changes, has its own icon, an orange dot in the menu bar and a "Dev" badge, and says that it never updates.

- **Cancel, pause and insert from the pill**: hover the waveform while dictating to show three buttons. × cancels (as ⎋), the middle one pauses listening and resumes it in the same dictation, ✓ inserts (as ↩︎). The app you dictate into keeps the focus.
- **Dictation starts again after a microphone change**: switching between AirPods and another input could make every dictation fail with "com.apple.coreaudio.avfaudio error -10868". Blablabla now listens at the format of the microphone actually in use.
- **No more ghost microphone** in Settings › Microphone: an internal macOS device, `CADefaultDeviceAggregate-…`, no longer shows in the list.
- **Settings comes to the front**: opened from the menu bar, Settings (and the welcome and Custom Words windows) no longer stays behind the app in front. While one of them is open, Blablabla has a Dock icon.
- **A shortcut taken by another app is reported**: if another app swallows the keys you type for a shortcut (Raycast holds ⌃Space for its dictation, for example), Settings says it is already taken instead of waiting.
- **Long shortcuts fit**: Settings is a little wider, so a shortcut such as ⌃⌥⇧⌘Space stays on one line next to its label, in every language.

## 1.5.1 — 3 December 2026

- **Line breaks by voice only after a pause**: « à la ligne », « nouveau paragraphe », "new line" or "new paragraph" now count only at the start of a dictation or right after punctuation, which the transcription adds when you pause. In 1.5.0, a sentence that merely used the words (« il n’y a pas de nouvelle ligne ici », "remove the trailing new line") was cut and lost a word. After a pause too, « à la ligne 12 », « à la ligne numéro 3 » or « à la ligne ci-dessous » stay as they are.

## 1.5.0 — 3 December 2026

- **Line breaks by voice**: say « à la ligne » or « nouveau paragraphe » when dictating in French, "new line" or "new paragraph" in English. The next line starts with a capital. « À la ligne 12 » or « à la ligne de départ » stay as they are.

## 1.4.4 — 2 December 2026

- **Dictation works with multi-input audio interfaces**: with an interface such as a Lewitt CONNECT 2 (4 input channels), the waveform moved but the text always came out empty. Blablabla now mixes the channels that carry sound into one.
- **Choose the microphone** in Settings › Dictation: the system default (as in System Settings › Sound), or a given one. While the chosen one is unplugged, Blablabla uses the system default.

## 1.4.3 — 2 December 2026

- **The welcome window no longer gets lost behind System Settings**: while you set Blablabla up, it has a Dock icon (and shows in ⌘Tab), and the window comes back by itself as soon as you allow the microphone or Accessibility. The icon goes away when the window closes.

## 1.4.2 — 2 December 2026

- **A shorter menu**: the menu bar no longer lists your last dictations. They are in the history, which the menu's "History…" item (⌘H) and the history shortcut (⌃⌥⇧H) open: ↩︎ pastes a dictation, ⌘↩︎ copies it.

## 1.4.1 — 2 December 2026

- **A pill without an outline**: the white line around the pill is gone; the coloured glow around it and under the waveform is enough.

## 1.4.0 — 2 December 2026

- **Blablabla speaks your language**: the app is in English, and in the 34 languages macOS offers. It follows the language of your Mac.
- **Dictation in your Mac's language**: a new install dictates in the Mac's language, if macOS can transcribe it, otherwise in English. If you already used Blablabla, nothing changes: you keep dictating in French unless you pick another language in Settings. Language names in Settings are shown in the app's language.
- **One history**: the menu bar opens the same panel as ⌃⌥⇧H, from a single "History…" item (⌘H). The panel shows how many dictations and words you have, and the time saved; a trash button deletes the selected dictation, and "clear all" can be clicked.
- **An even edge on the pill**: the white edge is now the same thin line all around, instead of thick at the top and faint at the bottom.
- **Accessibility stays granted**: a test build of Blablabla made on your Mac no longer takes away the installed app's Accessibility permission.

## 1.3.0 — 1 December 2026

- **Easier to read pill and history**: darker glass and white text, in light and dark mode alike, whatever the background.
- **A big waveform, the text as a subtitle**: the pill now shows only the waveform, which fills its whole height. The text writes itself on one line above it, on a dark background: words come in on the right and fade out on the left, with no line breaks. The subtitle disappears a few seconds after the last word. Can be turned off in Settings.

## 1.2.0 — 1 December 2026

- **The history from the keyboard**: ⌃⌥⇧H (configurable, can be turned off) opens a panel over the current app. Type to search, ↑↓ to choose, ↩︎ pastes the dictation where the cursor was, ⌘↩︎ copies it, ⌘⌫ deletes it, ⇧⌘⌫ clears the whole history.
- **"Paste Last Dictation"** in the menu, to recover from a paste into the wrong field.
- **⎋ never loses anything**: a cancelled dictation (three words or more) goes to the history, marked "Cancelled", without being inserted.
- **Statistics** in the history: dictations, words, and the time saved compared with typing at 40 words a minute.
- **Reduce motion** (Accessibility): the pill fades in and characters appear without blur. In Low Power Mode, the text is drawn at 30 frames per second.
- **Less work during a dictation**: the text is redrawn only while it is being written, the glow and the edge run at 30 frames per second, hidden lines are no longer drawn.
- **App half the size**: 856 KB instead of 1.4 MB.
- **Custom words really work.** Measurements show that the macOS engine ignores the list it is given. So Blablabla corrects the final text itself: a misheard word, not in the dictionary and very close to one of your words, is replaced ("Graffana" becomes "Grafana", "bla-bla-bla" becomes "Blablabla", "github" becomes "GitHub"). A real word is never touched ("commis" stays "commis").
- **Replacements** in the word list: "heard => written", for example "poule request => pull request".
- **Softer start sound**: a short purr, played once the microphone is open (the old "pop" stuttered while the microphone opened). It tells you that you can speak.
- **Capitals that fit the context**: dictated mid-sentence, "Il faut" becomes "il faut". Only for common words, never for a name.

## 1.1.0 — 1 December 2026

- **Built-in update, checked by the app itself**: it downloads the archive, checks its SHA-256 checksum and its signature with Blablabla's key before replacing anything, instead of running the downloaded install script.
- **↩︎ never sends anything**, even with a modifier key: during a dictation, ⇧↩︎, ⌘↩︎, ⌥↩︎ and ⌃↩︎ insert too, instead of going through to the app (where they could send a message).
- **Automatic space**: dictated right after a word or a full stop, the text comes in with the missing space before it. No space at the start of a field, or after a space, an apostrophe, an opening bracket or an opening quote.
- **Dictation language** to choose in Settings, among the languages macOS transcribes on device (French by default). macOS downloads a new language's model when needed.
- **Soft sounds** at the start of a dictation and on insert, which can be turned off.
- **History** limited to the last 2,000 dictations.
- **Snappier animations**: the pill opens in 0.3 s, the text writes itself in 0.4 s.

## 1.0.0 — 1 December 2026

First public release.

- **Dictation on the Mac** with the macOS 27 speech recognition engine: neither your voice nor
  your text leaves the machine. The microphone opens in 40 ms, the final text is ready about
  60 ms after ↩︎.
- **⌃⌥⇧Space** to dictate (shortcut configurable in Settings), **↩︎** inserts into the app you
  were writing in without ever sending anything, **⎋** cancels. Holding the shortcut down and
  releasing it inserts too.
- **Liquid Glass pill** at the bottom of the screen: a waveform that follows your voice, text
  that writes itself character by character at the display's pace (120 Hz on ProMotion).
- **Insertion** through the clipboard, which gets its previous contents back once the text is
  pasted. Without the Accessibility permission, the text stays copied and Blablabla says so.
- **History** in the menu bar and in its own window (search, copy, delete), text only.
- **Custom words** for jargon, names and acronyms.
- **Guided first launch**: Microphone and Accessibility permissions, download of the dictation
  model, open at login.
- **Switching microphones** mid-dictation (AirPods, USB microphone) without losing the
  dictation.
- **Updates**: Blablabla flags a new version and installs it on request. Every version is
  signed with the same key: macOS keeps the permissions.
