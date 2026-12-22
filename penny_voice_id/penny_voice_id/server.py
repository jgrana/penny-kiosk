"""The small HTTP service Home Assistant asks "who is this?".

GET    /api/info                   settings and the people it knows (no voiceprints)
POST   /api/identify               body: WAV -> who it is, with scores
PUT    /api/speakers/{id}          {"name": "John"}: add or rename a person
POST   /api/speakers/{id}/samples  body: WAV -> one more sample, unless it sounds like someone else
DELETE /api/speakers/{id}          forget a person: voiceprint and recordings
POST   /api/calibrate              how well the people can be told apart (changes nothing)

Only addresses in `allowed` are answered. Home Assistant Core runs on the host network, so its
requests reach an app from 172.30.32.1. Voices never leave this service, and the audio of an
ordinary request is not kept.
"""

from __future__ import annotations

import asyncio
from collections.abc import Iterable
import logging
import time
from typing import Any
import wave

from aiohttp import web

from .audio import RATE, from_wav, speech_only
from .speakers import SpeakerStore, normalize

_LOGGER = logging.getLogger(__name__)

HOME_ASSISTANT = "172.30.32.1"
MAX_WAV_BYTES = 4 * 1024 * 1024
MAX_SPEECH = 8.0  # seconds of speech looked at
SAMPLE_MIN_SPEECH = 1.5  # a sample needs a little more than a question does
SAMPLE_CHECK_AFTER = 3  # from this many samples on, a new one must sound like the others
SAMPLE_MIN_SCORE = 0.35


def build_app(store: SpeakerStore, embedder: Any, allowed: Iterable[str]) -> web.Application:
    allow = frozenset(allowed)

    @web.middleware
    async def guard(request: web.Request, handler: Any) -> web.StreamResponse:
        if request.remote not in allow:
            _LOGGER.warning("Refused a request from %s", request.remote)
            raise web.HTTPForbidden(text="only Home Assistant may ask")
        try:
            return await handler(request)
        except (ValueError, wave.Error, EOFError) as err:
            raise web.HTTPBadRequest(text=str(err)) from err

    async def run(func: Any, *args: Any) -> Any:
        return await asyncio.get_running_loop().run_in_executor(None, func, *args)

    routes = web.RouteTableDef()

    @routes.get("/api/info")
    async def info(_: web.Request) -> web.Response:
        return web.json_response(
            {**store.settings(), "speakers": [s.summary() for s in store.speakers.values()]}
        )

    def _identify(body: bytes) -> dict[str, Any]:
        started = time.perf_counter()
        speech = speech_only(from_wav(body), MAX_SPEECH)
        seconds = round(len(speech) / RATE, 2)
        if seconds < store.min_speech:
            answer: dict[str, Any] = {"speaker": None, "speaker_reason": "too short"}
        else:
            answer = store.identify(embedder.embed(speech)).to_dict()
        answer["speech_seconds"] = seconds
        answer["took_ms"] = round((time.perf_counter() - started) * 1000)
        return answer

    @routes.post("/api/identify")
    async def identify(request: web.Request) -> web.Response:
        answer = await run(_identify, await request.read())
        _LOGGER.info(
            "%s (score %s, %.1f s of speech, %d ms): %s",
            answer["speaker"] or "unknown",
            answer.get("speaker_score", "-"),
            answer["speech_seconds"],
            answer["took_ms"],
            answer["speaker_reason"],
        )
        return web.json_response(answer)

    @routes.put("/api/speakers/{id}")
    async def upsert(request: web.Request) -> web.Response:
        body = await request.json()
        speaker_id = request.match_info["id"]
        known = store.speakers.get(speaker_id)
        speaker = await run(
            store.upsert, speaker_id, body.get("name"), known.threshold if known else None
        )
        return web.json_response(speaker.summary())

    def _add(speaker_id: str, body: bytes) -> dict[str, Any]:
        audio = from_wav(body)
        speech = speech_only(audio, MAX_SPEECH)
        seconds = round(len(speech) / RATE, 2)
        speaker = store.speakers[speaker_id]
        result: dict[str, Any] = {"added": False, "speech_seconds": seconds}
        if seconds < SAMPLE_MIN_SPEECH:
            return {**result, "reason": "too short", "samples": len(speaker.samples)}
        vector = normalize(embedder.embed(speech))
        if len(speaker.samples) >= SAMPLE_CHECK_AFTER:
            score = float(vector @ speaker.voiceprint())
            if score < SAMPLE_MIN_SCORE:
                return {
                    **result,
                    "reason": "sounds different",
                    "score": round(score, 3),
                    "samples": len(speaker.samples),
                }
        score = store.add_sample(speaker_id, vector, seconds, audio=audio)
        return {
            "added": True,
            "speech_seconds": seconds,
            "score": None if score is None else round(score, 3),
            "samples": len(speaker.samples),
        }

    def speaker_or_404(request: web.Request) -> str:
        speaker_id = request.match_info["id"]
        if speaker_id not in store.speakers:
            raise web.HTTPNotFound(text="unknown speaker")
        return speaker_id

    @routes.post("/api/speakers/{id}/samples")
    async def add_sample(request: web.Request) -> web.Response:
        speaker_id = speaker_or_404(request)
        result = await run(_add, speaker_id, await request.read())
        _LOGGER.info("Sample for %s: %s", speaker_id, result)
        return web.json_response(result)

    @routes.delete("/api/speakers/{id}")
    async def delete(request: web.Request) -> web.Response:
        speaker_id = speaker_or_404(request)
        await run(store.delete, speaker_id)
        _LOGGER.info("Forgot %s", speaker_id)
        return web.json_response({"deleted": speaker_id})

    @routes.post("/api/calibrate")
    async def calibrate(_: web.Request) -> web.Response:
        return web.json_response(await run(store.calibrate))

    app = web.Application(middlewares=[guard], client_max_size=MAX_WAV_BYTES)
    app.add_routes(routes)
    return app
