"""Voice Fast Lane: local commands with no model call, plus live STT from the local whisper server."""

from __future__ import annotations

import io
import logging
import os
import re
import threading
import time
import urllib.request
import uuid
import wave
from array import array
from typing import Any, Optional

from agent.transcription_provider import TranscriptionProvider, TranscriptionStreamSession

from . import lane

logger = logging.getLogger(__name__)

URL = os.environ.get("HERMES_BAR_WHISPER") or "http://127.0.0.1:8910/inference"
RATE = 16000
BYTES_PER_S = RATE * 2
WINDOW = BYTES_PER_S // 10
SPEECH_RMS = 300
MIN_AUDIO_S = 0.5
IDLE_S = 5.0
_opener = urllib.request.build_opener(urllib.request.ProxyHandler({}))


def whisper(wav: bytes, timeout: float = 90) -> str:
    boundary = uuid.uuid4().hex
    body = (f"--{boundary}\r\nContent-Disposition: form-data; name=\"response_format\"\r\n\r\ntext\r\n"
            f"--{boundary}\r\nContent-Disposition: form-data; name=\"file\"; filename=\"a.wav\"\r\n"
            "Content-Type: audio/wav\r\n\r\n").encode() + wav + f"\r\n--{boundary}--\r\n".encode()
    request = urllib.request.Request(URL, body, {"Content-Type": f"multipart/form-data; boundary={boundary}"})
    with _opener.open(request, timeout=timeout) as response:
        return " ".join(response.read().decode("utf-8", "replace").split())


def to_wav(pcm: bytes) -> bytes:
    out = io.BytesIO()
    with wave.open(out, "wb") as f:
        f.setnchannels(1)
        f.setsampwidth(2)
        f.setframerate(RATE)
        f.writeframes(pcm)
    return out.getvalue()


def has_speech(pcm: bytes) -> bool:
    for start in range(0, len(pcm) - WINDOW + 1, WINDOW):
        window = array("h")
        window.frombytes(pcm[start:start + WINDOW])
        if (sum(s * s for s in window) / len(window)) ** 0.5 >= SPEECH_RMS:
            return True
    return False


class LiveSession(TranscriptionStreamSession):
    """Re-transcribes the growing utterance; the last pass is the final text when only silence followed."""

    def __init__(self) -> None:
        self._pcm = bytearray()
        self._lock = threading.Lock()
        self._stop = threading.Event()
        self._pushed = time.monotonic()
        self._text, self._covered = "", 0
        self._early: Optional[lane.Command] = None
        self._heard: Optional[lane.Command] = None
        self._worker = threading.Thread(target=self._loop, name="fast-lane-stt", daemon=True)
        self._worker.start()

    def push_audio(self, chunk: bytes) -> None:
        with self._lock:
            self._pcm += chunk
            self._pushed = time.monotonic()

    def partial_transcript(self) -> str:
        return self._text

    def _snapshot(self) -> bytes:
        with self._lock:
            return bytes(self._pcm[:len(self._pcm) - len(self._pcm) % 2])

    def _loop(self) -> None:
        wait = 0.1
        # A cancelled take is never finalized: it just stops being fed.
        while not self._stop.wait(wait) and time.monotonic() - self._pushed < IDLE_S:
            wait = 0.1
            pcm = self._snapshot()
            if len(pcm) < MIN_AUDIO_S * BYTES_PER_S or not has_speech(pcm[self._covered:]):
                continue
            started = time.monotonic()
            try:
                text = whisper(to_wav(pcm), timeout=20)
            except Exception as exc:
                logger.warning("live STT pass failed: %s", exc)
                wait = 1.0
                continue
            self._text, self._covered = text, len(pcm)
            # Long takes cost more per pass: leave the GPU as much rest as each pass took.
            wait = max(0.1, time.monotonic() - started if len(pcm) > 15 * BYTES_PER_S else 0)
            if self._early is None and not self._stop.is_set():
                command, heard = lane.parse_early(text), self._heard
                self._heard = command
                if command and command == heard:  # two passes agree: a cut-off word is often misheard
                    self._early = command
                    logger.info("fast lane early start on %r", text)
                    threading.Thread(target=lane.execute, args=(command,), daemon=True).start()

    def finalize(self) -> dict[str, Any]:
        self._stop.set()
        self._worker.join(20)
        try:
            pcm = self._snapshot()
            if not self._text or has_speech(pcm[self._covered:]):
                self._text = whisper(to_wav(pcm)) if pcm else ""
            return {"success": True, "transcript": self._text, "provider": "fastlane"}
        except Exception as exc:
            return {"success": False, "transcript": "", "provider": "fastlane", "error": f"local whisper: {exc}"}


class FastLaneSTT(TranscriptionProvider):
    @property
    def name(self) -> str:
        return "fastlane"

    @property
    def display_name(self) -> str:
        return "Local Whisper (fast lane)"

    def is_available(self) -> bool:
        return True

    @property
    def streaming_capable(self) -> bool:
        return True

    def open_stream_session(self, *, language: Optional[str] = None, prompt: Optional[str] = None) -> LiveSession:
        return LiveSession()

    def transcribe(self, file_path: str, *, model: Optional[str] = None, language: Optional[str] = None,
                   **extra: Any) -> dict[str, Any]:
        import subprocess
        try:
            wav = subprocess.run(["/usr/bin/ffmpeg", "-nostdin", "-v", "error", "-i", file_path, "-ar", str(RATE),
                                  "-ac", "1", "-f", "s16le", "-"], capture_output=True, check=True, timeout=60).stdout
            return {"success": True, "transcript": whisper(to_wav(wav)), "provider": self.name}
        except Exception as exc:
            return {"success": False, "transcript": "", "provider": self.name, "error": f"local whisper: {exc}"}


def _pre_llm_call(user_message: Any = None, platform: str = "", parent_session_id: str = "",
                  **_: Any) -> Optional[dict[str, Any]]:
    if platform != "desktop" or parent_session_id or not isinstance(user_message, str):
        return None
    text = re.split(r"\n\s*\[(?:Voice|Note|System|The user)\b", user_message)[0].strip()
    if not text or len(text) > 160:
        return None
    command = lane.parse(text)
    if command:
        reply = lane.execute(command)
        return {"action": "block", "message": reply} if reply else None
    early = lane.parse_early(text)
    if early and lane.recently_ran(early):
        return {"context": f"[Voice fast lane: {early.label} was already opened while the user was speaking. "
                           "Do not open it again; do the rest of the request.]"}
    return None


def register(ctx: Any) -> None:
    ctx.register_transcription_provider(FastLaneSTT())
    ctx.register_hook("pre_llm_call", _pre_llm_call)
