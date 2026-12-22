"""Start the service. Options come from the app's configuration page (/data/options.json)."""

import json
import logging
import os
from pathlib import Path

from aiohttp import web

from .embedder import Embedder
from .server import HOME_ASSISTANT, build_app
from .speakers import SpeakerStore


def main() -> None:
    logging.basicConfig(level=logging.INFO, format="%(asctime)s %(levelname)s %(message)s")
    data = Path(os.environ.get("PENNY_VOICE_DATA", "/data"))
    model = Path(os.environ.get("PENNY_VOICE_MODEL", "/app/model.onnx"))
    port = int(os.environ.get("PENNY_VOICE_PORT", "10351"))
    allowed = os.environ.get("PENNY_VOICE_ALLOW", HOME_ASSISTANT).split(",")
    file = data / "options.json"
    options = json.loads(file.read_text(encoding="utf-8")) if file.is_file() else {}
    store = SpeakerStore(
        data / "speakers.json",
        float(options.get("threshold", 0.45)),
        float(options.get("margin", 0.05)),
        float(options.get("min_speech", 1.0)),
    )
    embedder = Embedder(model, int(options.get("threads", 2)))
    logging.info("Penny Voice ID: %d voice(s) known, listening on %d", len(store.speakers), port)
    web.run_app(build_app(store, embedder, allowed), port=port, access_log=None, print=None)


if __name__ == "__main__":
    main()
