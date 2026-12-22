"""python -m unittest discover tests   (needs numpy and aiohttp; the voice model is faked)"""

import io
from pathlib import Path
import sys
import tempfile
import unittest
import wave

from aiohttp.test_utils import AioHTTPTestCase
import numpy as np

sys.path.insert(0, str(Path(__file__).parents[1]))
from penny_voice_id.server import build_app  # noqa: E402
from penny_voice_id.speakers import SpeakerStore  # noqa: E402

RATE = 16000


def voice(hz: float, seconds: float) -> bytes:
    """A tone stands in for a voice; the fake embedder tells tones apart by pitch."""
    t = np.arange(int(RATE * seconds)) / RATE
    audio = np.concatenate([np.zeros(RATE // 2), 0.3 * np.sin(2 * np.pi * hz * t), np.zeros(RATE // 2)])
    out = io.BytesIO()
    with wave.open(out, "wb") as w:
        w.setnchannels(1), w.setsampwidth(2), w.setframerate(RATE)
        w.writeframes((audio * 32767).astype("<i2").tobytes())
    return out.getvalue()


class FakeEmbedder:
    def embed(self, speech):
        peak = np.argmax(np.abs(np.fft.rfft(speech, RATE)))
        return np.eye(8, dtype=np.float32)[min(7, int(peak // 100))]


class ServerTest(AioHTTPTestCase):
    allow = ("127.0.0.1",)

    async def get_application(self):
        self.dir = tempfile.TemporaryDirectory()
        self.addCleanup(self.dir.cleanup)
        self.store = SpeakerStore(Path(self.dir.name) / "speakers.json", 0.45, 0.05)
        return build_app(self.store, FakeEmbedder(), self.allow)

    async def add(self, who, hz, seconds=2):
        r = await self.client.post(f"/api/speakers/{who}/samples", data=voice(hz, seconds))
        return await r.json()

    async def who(self, hz, seconds=2):
        return await (await self.client.post("/api/identify", data=voice(hz, seconds))).json()

    async def test_learns_and_recognizes(self):
        for who in ("john", "steph"):
            self.assertEqual((await self.client.put(f"/api/speakers/{who}", json={"name": who})).status, 200)
        for _ in range(3):
            self.assertTrue((await self.add("john", 150))["added"])
            self.assertTrue((await self.add("steph", 350))["added"])
        self.assertEqual((await self.who(150))["speaker"], "john")
        self.assertEqual((await self.who(350))["speaker"], "steph")
        self.assertIsNone((await self.who(550))["speaker"])
        short = await self.who(150, 0.3)
        self.assertEqual((short["speaker"], short["speaker_reason"]), (None, "too short"))
        # someone else can't slip into a voice that is being learned
        other = await self.add("john", 350)
        self.assertEqual((other["added"], other["reason"], other["samples"]), (False, "sounds different", 3))
        self.assertEqual((await self.add("john", 150, 0.8))["reason"], "too short")
        # still known after a restart; gone after "forget"
        self.assertEqual(set(SpeakerStore(self.store.path, 0.45, 0.05).speakers), {"john", "steph"})
        self.assertEqual((await self.client.delete("/api/speakers/john")).status, 200)
        self.assertIsNone((await self.who(150))["speaker"])
        self.assertFalse((Path(self.dir.name) / "recordings" / "john").exists())

    async def test_bad_input(self):
        self.assertEqual((await self.client.post("/api/identify", data=b"not a wav")).status, 400)
        self.assertEqual((await self.client.post("/api/identify", data=b"")).status, 400)
        self.assertEqual((await self.client.post("/api/speakers/nobody/samples", data=voice(150, 2))).status, 404)
        self.assertEqual((await self.client.put("/api/speakers/..%2Fx", json={"name": "x"})).status, 400)
        self.assertIsNone((await self.who(150))["speaker"])


class RefusesOthers(ServerTest):
    allow = ("172.30.32.1",)

    async def test_learns_and_recognizes(self):
        self.assertEqual((await self.client.get("/api/info")).status, 403)
        self.assertEqual((await self.client.put("/api/speakers/john", json={"name": "x"})).status, 403)
        self.assertEqual(self.store.speakers, {})

    async def test_bad_input(self):
        self.assertEqual((await self.client.post("/api/identify", data=b"x")).status, 403)


if __name__ == "__main__":
    unittest.main()
