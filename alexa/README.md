# Breeze on Alexa

An experiment, not part of any release: "Alexa, abre minha vitrola", then "Marisa Monte".

The skill is called "minha vitrola" because Alexa takes "abre Breeze" for songs of that name.

1. Alexa sends the words to a Cloudflare Worker (`src/`).
2. The Worker asks the paired Breeze over a WebSocket it keeps open.
3. Breeze finds the song and answers with a stream link.
4. The Echo plays the link itself, so "Alexa, para" stops it.
5. The Worker keeps the queue: Breeze sends related songs, and the links of the next two are fetched
   while a song plays, so "próxima" and the end of a song do not have to wait for the phone.

The Worker answers only requests Amazon signed for this one skill, and passes on only links to
YouTube's audio servers. Breeze is paired with a code Alexa says, once per Alexa account.

```sh
npm install
npm test        # the real Worker code, with a made-up Amazon
```

## Not proven yet

Only a real Echo can tell. Settings → Alexa in Breeze shows what the Echo answered:

- `MEDIA_ERROR_INVALID_REQUEST`: YouTube turned the Echo down. A link only plays for the address it
  was given to. Breeze therefore asks over IPv4, which everything on one Wi-Fi shares.
- `MEDIA_ERROR_UNKNOWN`: most likely the Echo cannot read YouTube's kind of MP4 file.
- No answer in time: Alexa waits about eight seconds in all, and Breeze gets six.

- Whether a sleeping phone answers in time. On Android, a foreground service (`AlexaService.kt`, beta
  only) keeps Breeze and its connection alive while an Alexa is paired, and starts it again after a
  restart. It holds the processor awake, which costs battery. The panel asks to leave Breeze out of
  battery optimisation, points at Xiaomi's own switches, and lists why Android ended Breeze before.

## Trying it

- Deploy with `npm run deploy`, then `npx wrangler secret put SKILL_ID` (several: with commas). Without it, every request
  is refused. It needs nothing beyond the free plan.
- Make a custom skill in Portuguese (BR) with its own endpoint, paste `skill/pt-BR.json` into the
  JSON editor, turn on the Audio Player interface, and use `https://…workers.dev/alexa` as the
  endpoint, with the wildcard certificate option.
- Turn on testing for "Development". An Echo on the same Amazon account, set to Portuguese, has it.
- Build Breeze with `--dart-define=BREEZE_ALEXA=https://…workers.dev`. Without it, Breeze has no
  trace of Alexa.
