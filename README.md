# Chirayomi ちら読み

Hold Shift over a Japanese or English word in any macOS app to look it up in your own [Yomitan](https://github.com/yomidevs/yomitan) dictionaries, and make an Anki card with the sentence it's in.

*ちらっと* (at a glance) + *読み* (reading).

**Early version.** Expect rough edges.

## How it works

1. While you hold the scan key, Chirayomi takes one picture of the area around the pointer. It takes another only when you move the pointer with the key still held. There is no continuous screen recording.
2. Apple's Vision framework reads the text on your Mac. Pictures aren't saved or sent anywhere.
3. The word under the pointer is looked up through the Yomitan API, with your dictionaries.
4. **＋** adds a card through AnkiConnect, using the card formats you set up in Yomitan. The sentence fields are filled in from the screen.

Chirayomi itself only talks to the Yomitan API and AnkiConnect addresses in its settings, which are on your Mac by default. Yomitan may fetch word audio from the sources you chose there.

## Requirements

- macOS 14 or later
- Yomitan in a running Chromium browser or Firefox, with the [Yomitan API](https://github.com/yomidevs/yomitan-api) installed and turned on
- Anki with [AnkiConnect](https://ankiweb.net/shared/info/2055492159), to make cards

If the API doesn't connect after you allow the permission Yomitan asks for, reload the extension.

To use Japanese and English without switching profiles, you need Yomitan 26.12.8.0 or later. Chirayomi then finds the profile for each language by itself. Older versions always look words up in Yomitan's active profile.

## Install

There's no download yet. Build it with the Xcode Command Line Tools (Swift 6):

```bash
./scripts/build-app.sh
```

Move `build/Chirayomi.app` to Applications and open it. Allow **Screen Recording** in System Settings → Privacy & Security, then open it again. The first launch after installing or updating takes up to a minute to get text recognition ready.

The app is signed ad hoc, so macOS asks for the permission again after each build. Set `SIGN_IDENTITY` to a certificate of yours to avoid that.

## Use

Hold Shift by itself and point at a word. The popup stays while the pointer is near it. Shift is ignored while you type or drag.

From the menu bar icon you can change the scan key, pause scanning, or ignore the app in front. Ignore the browser that has Yomitan, or both popups will appear.

Other settings are in `~/Library/Application Support/Chirayomi/config.json`, read at launch and when you change a setting from the menu:

| Key | Default | |
|---|---|---|
| `scanKey` | `shift` | `shift`, `control`, `option` or `command` |
| `yomitanURL` | `http://127.0.0.1:19633` | |
| `ankiConnectURL` | `http://127.0.0.1:8765` | |
| `ankiConnectKey` | | If you set one in AnkiConnect |
| `tags` | `["chirayomi"]` | Added to each card |
| `profiles` | `{}` | Yomitan profiles by language, such as `{"ja": 0, "en": 1}`, if the automatic choice is wrong |
| `ignoredApps` | `[]` | Bundle identifiers |

## Limits

- macOS only. Versions for Windows or Linux aren't planned.
- Horizontal text only, in Japanese and English.
- Text recognition makes mistakes. Check the sentence on the card.
- A sentence that runs outside the captured area (1200 × 260 points) is cut off.
- The screenshot, clipboard and URL markers of Yomitan are left empty.

## Development

`ChirayomiCore` picks the word and sentence, and talks to Yomitan and Anki. It gets text with a box for each character and doesn't know where that came from. `Chirayomi` is the macOS part: capture, recognition, scan key and popup. A port to another system would replace the second part.

```bash
./scripts/test.sh
```

To try a lookup on a picture, without any permission and without adding a card:

```bash
.build/debug/Chirayomi --probe picture.png 416 76
```

## License

[GPL-3.0](LICENSE). Chirayomi is an independent project, not affiliated with Yomitan or Anki.
