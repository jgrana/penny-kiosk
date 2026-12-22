# Penny Voice ID

Tells Penny (the Grana family's Home Assistant) which family member is speaking.

Home Assistant sends it the audio of a request; it answers with a name or "unknown". It is used by
`penny/voice.py` in jgrana/penny-view-assist, which also records the voices ("Hey Penny, learn my voice").

- Everything runs on this device. No ports are published and only Home Assistant is answered.
- `/data/speakers.json` holds the voiceprints and `/data/recordings/` the sample sentences. Both are left
  out of backups on purpose: after restoring on a new device, record the voices again.
- The audio of ordinary requests is not kept.
- It is a convenience, not a lock: a recording of someone's voice can fool it.

`audio.py`, `embedder.py` and `speakers.py` are unchanged copies from
[Assist Speaker ID](https://github.com/witold-gren/home-assistant-assist-speaker-id) 0.4.0 (commit `fedbed5`,
Apache License 2.0, see `LICENSE`). The voice model is 3D-Speaker CAM++ (zh+en, "advanced"), through sherpa-onnx.
