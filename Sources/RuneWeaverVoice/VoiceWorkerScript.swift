// Rune Weaver Voice — Embedded UNIX-socket Python worker for local Whisper and Kokoro.

import Foundation

/// Owns the self-contained stdlib HTTP-over-UNIX-socket worker script installed into the voice venv.
enum VoiceWorkerScript {
    /// Worker script source written to `~/.runeweaver/venv/voice/voice_worker.py`.
    static let source = """
    #!/usr/bin/env python3
    import argparse
    import hashlib
    import io
    import json
    import os
    import signal
    import socketserver
    import sys
    import threading
    import time
    import wave
    from http.server import BaseHTTPRequestHandler

    KOKORO_VOICES = [
        {"id": "af_heart", "name": "Heart (US Female)", "language": "en-US", "provider": "kokoro", "quality": "neural"},
        {"id": "af_bella", "name": "Bella (US Female)", "language": "en-US", "provider": "kokoro", "quality": "neural"},
        {"id": "af_nicole", "name": "Nicole (US Female)", "language": "en-US", "provider": "kokoro", "quality": "neural"},
        {"id": "af_sarah", "name": "Sarah (US Female)", "language": "en-US", "provider": "kokoro", "quality": "neural"},
        {"id": "af_sky", "name": "Sky (US Female)", "language": "en-US", "provider": "kokoro", "quality": "neural"},
        {"id": "am_adam", "name": "Adam (US Male)", "language": "en-US", "provider": "kokoro", "quality": "neural"},
        {"id": "am_michael", "name": "Michael (US Male)", "language": "en-US", "provider": "kokoro", "quality": "neural"},
        {"id": "bf_emma", "name": "Emma (UK Female)", "language": "en-GB", "provider": "kokoro", "quality": "neural"},
        {"id": "bm_george", "name": "George (UK Male)", "language": "en-GB", "provider": "kokoro", "quality": "neural"},
    ]

    # Pins are immutable commit revisions, hash-verified before load.
    # "medium" stays unmapped (no verified revision) and falls back to base.
    WHISPER_REPOS = {
        "tiny": ("mlx-community/whisper-tiny-mlx", "14e633c25eae12ad3089471a3d0ab37cda3a3c40"),
        "tiny.en": ("mlx-community/whisper-tiny.en-mlx", "5f4dafbb28e62a53c1b10426ff7eed36ca733bf7"),
        "base": ("mlx-community/whisper-base-mlx", "1e3e249fb8d01c655324bd6841b1deadffd6d04c"),
        "base.en": ("mlx-community/whisper-base.en-mlx", "6ac2874625eeb5d3cdcf8e54c8d89ee1cdbbee9c"),
        "small": ("mlx-community/whisper-small-mlx", "a47d1d23faf7bc4bdd514d2fbf7c885045b20d38"),
        "small.en": ("mlx-community/whisper-small.en-mlx", "1fa3439a64ecf5b59b4544e010f67d7a84537194"),
        "medium.en": ("mlx-community/whisper-medium.en-mlx", "8d0335069b551e8586b8a4680674403d9417dfe4"),
        "large-v3-turbo": ("mlx-community/whisper-large-v3-turbo", "f7f36a552f0b2fe385e92622c39b334c817c08d4"),
    }

    KOKORO_REPO = "mlx-community/Kokoro-82M-bf16"
    KOKORO_REVISION = "a71e4d38b236d968966a2002c4c895dbd12b1c3c"

    def _module_present(name):
        import importlib.util
        return importlib.util.find_spec(name) is not None

    def _sha256_of_file(path):
        digest = hashlib.sha256()
        with open(path, "rb") as fh:
            for chunk in iter(lambda: fh.read(1024 * 1024), b""):
                digest.update(chunk)
        return digest.hexdigest()

    def _verify_pinned_snapshot(repo_id, revision):
        from huggingface_hub import HfApi, snapshot_download
        try:
            info = HfApi().model_info(repo_id, revision=revision, files_metadata=True)
        except TypeError:
            info = HfApi().model_info(repo_id, revision=revision)
        resolved = info.sha or ""
        if len(revision) != 40 or resolved != revision:
            raise RuntimeError("pinned model verification failed")
        local_dir = snapshot_download(repo_id=repo_id, revision=revision)
        for sibling in info.siblings or []:
            target = os.path.join(local_dir, sibling.rfilename)
            if not os.path.isfile(target):
                raise RuntimeError("pinned model verification failed")
            if sibling.lfs is not None and sibling.lfs.sha256:
                if os.path.getsize(target) != sibling.lfs.size:
                    raise RuntimeError("pinned model verification failed")
                if _sha256_of_file(target) != sibling.lfs.sha256:
                    raise RuntimeError("pinned model verification failed")
            elif sibling.size is not None and os.path.getsize(target) != sibling.size:
                raise RuntimeError("pinned model verification failed")
        return local_dir

    class VoiceState:
        def __init__(self, idle_unload_seconds):
            self.lock = threading.Lock()
            self.idle_unload_seconds = max(0, int(idle_unload_seconds))
            self.last_used = time.monotonic()
            self.stt_ready = _module_present("mlx_whisper")
            self.tts_ready = _module_present("mlx_audio") or _module_present("kokoro")
            self.loaded_whisper_model = None
            self.tts_model = None
            self.loaded_tts_model = None
            self._pinned_paths = {}

        def touch(self):
            self.last_used = time.monotonic()

        def maybe_unload(self):
            if self.idle_unload_seconds <= 0:
                return
            with self.lock:
                if time.monotonic() - self.last_used < self.idle_unload_seconds:
                    return
                if self.tts_model is not None or self.loaded_whisper_model is not None:
                    self.tts_model = None
                    self.loaded_tts_model = None
                    self.loaded_whisper_model = None
                    try:
                        import mlx.core as mx
                        mx.clear_cache()
                    except Exception:
                        pass

        def _pinned_path(self, repo_id, revision):
            key = (repo_id, revision)
            if key not in self._pinned_paths:
                self._pinned_paths[key] = _verify_pinned_snapshot(repo_id, revision)
            return self._pinned_paths[key]

        def transcribe(self, wav_path, model_name, language):
            if not self.stt_ready:
                raise RuntimeError("mlx-whisper is not installed")
            if not os.path.isfile(wav_path):
                raise ValueError("wav file not found")
            repo, revision = WHISPER_REPOS.get(model_name, WHISPER_REPOS["base"])
            with self.lock:
                import mlx_whisper
                # mlx-whisper has no revision argument, so the pinned snapshot
                # is materialized and hash-verified first and passed by path.
                model_path = self._pinned_path(repo, revision)
                kwargs = {"path_or_hf_repo": model_path, "verbose": False}
                if language and language != "auto":
                    kwargs["language"] = language.split("-")[0]
                result = mlx_whisper.transcribe(wav_path, **kwargs)
                self.loaded_whisper_model = model_name
                self.touch()
                text = (result.get("text") or "").strip()
                detected = result.get("language") or language or "auto"
                return {"text": text, "language": detected}

        def _ensure_tts(self):
            if self.tts_model is not None:
                return self.tts_model
            try:
                import torch
                if hasattr(torch, "jit") and not hasattr(torch.jit, "script"):
                    torch.jit.script = lambda obj, *args, **kwargs: obj
            except Exception:
                pass
            from mlx_audio.tts.utils import load_model
            # Verify the pinned snapshot before the library loads it by repo id.
            self._pinned_path(KOKORO_REPO, KOKORO_REVISION)
            self.tts_model = load_model(KOKORO_REPO, revision=KOKORO_REVISION)
            self.loaded_tts_model = KOKORO_REPO
            return self.tts_model

        def synthesize(self, text, voice, speed):
            if not self.tts_ready:
                raise RuntimeError("Kokoro TTS (mlx-audio) is not installed")
            import numpy as np
            voice_id = voice.strip() if voice else "af_heart"
            if voice_id.startswith("-") or voice_id not in {entry["id"] for entry in KOKORO_VOICES}:
                raise ValueError("unknown voice")
            lang_code = "b" if voice_id.startswith("b") else "a"
            spd = max(0.5, min(2.0, float(speed or 1.0)))
            with self.lock:
                model = self._ensure_tts()
                chunks = []
                sample_rate = 24000
                for item in model.generate(text=text, voice=voice_id, speed=spd, lang_code=lang_code):
                    audio = np.asarray(item.audio, dtype=np.float32)
                    if audio.ndim > 1:
                        audio = audio.reshape(-1)
                    chunks.append(audio)
                    if getattr(item, "sample_rate", None):
                        sample_rate = int(item.sample_rate)
                self.touch()
                if not chunks:
                    raise RuntimeError("Kokoro produced no audio")
                pcm = np.concatenate(chunks)
                pcm16 = np.clip(pcm * 32767.0, -32768, 32767).astype(np.int16)
                buf = io.BytesIO()
                with wave.open(buf, "wb") as wf:
                    wf.setnchannels(1)
                    wf.setsampwidth(2)
                    wf.setframerate(sample_rate)
                    wf.writeframes(pcm16.tobytes())
                return buf.getvalue()

    class UnixHTTPServer(socketserver.ThreadingMixIn, socketserver.UnixStreamServer):
        daemon_threads = True
        allow_reuse_address = True

    def make_handler(state):
        class Handler(BaseHTTPRequestHandler):
            protocol_version = "HTTP/1.1"

            def log_message(self, format, *args):
                return

            def _send_json(self, code, payload):
                raw = json.dumps(payload).encode("utf-8")
                self.send_response(code)
                self.send_header("Content-Type", "application/json")
                self.send_header("Content-Length", str(len(raw)))
                self.send_header("Connection", "close")
                self.end_headers()
                self.wfile.write(raw)

            def _send_bytes(self, code, content_type, raw):
                self.send_response(code)
                self.send_header("Content-Type", content_type)
                self.send_header("Content-Length", str(len(raw)))
                self.send_header("Connection", "close")
                self.end_headers()
                self.wfile.write(raw)

            def _read_json(self):
                length = int(self.headers.get("Content-Length", "0"))
                if length <= 0 or length > 2 * 1024 * 1024:
                    raise ValueError("invalid request length")
                return json.loads(self.rfile.read(length).decode("utf-8"))

            def do_GET(self):
                if self.path == "/health":
                    self._send_json(200, {
                        "status": "ok",
                        "sttReady": state.stt_ready,
                        "ttsReady": state.tts_ready,
                        "loadedWhisperModel": state.loaded_whisper_model,
                        "loadedTTSModel": state.loaded_tts_model,
                    })
                    return
                if self.path == "/voices":
                    self._send_json(200, {"voices": KOKORO_VOICES if state.tts_ready else []})
                    return
                self._send_json(404, {"error": "not found"})

            def do_POST(self):
                try:
                    body = self._read_json()
                    if self.path == "/transcribe":
                        res = state.transcribe(
                            body.get("wavPath", ""),
                            body.get("model", "base"),
                            body.get("language", "auto"),
                        )
                        self._send_json(200, res)
                        return
                    if self.path == "/synthesize":
                        wav = state.synthesize(
                            body.get("text", ""),
                            body.get("voice", ""),
                            body.get("speed", 1.0),
                        )
                        self._send_bytes(200, "audio/wav", wav)
                        return
                    self._send_json(404, {"error": "not found"})
                except ValueError as exc:
                    print(f"[voice-worker] 400 {self.path}: {exc}", file=sys.stderr, flush=True)
                    self._send_json(400, {"error": str(exc)})
                except Exception as exc:
                    import traceback
                    traceback.print_exc(file=sys.stderr)
                    sys.stderr.flush()
                    self._send_json(500, {"error": str(exc)})
        return Handler

    def main():
        parser = argparse.ArgumentParser()
        parser.add_argument("--socket", required=True)
        parser.add_argument("--idle-unload-seconds", type=int, default=300)
        args = parser.parse_args()

        sock_dir = os.path.dirname(args.socket)
        if sock_dir:
            os.makedirs(sock_dir, mode=0o700, exist_ok=True)
        if os.path.exists(args.socket):
            os.unlink(args.socket)

        state = VoiceState(args.idle_unload_seconds)
        server = UnixHTTPServer(args.socket, make_handler(state))
        os.chmod(args.socket, 0o600)

        stop_event = threading.Event()
        def _idle_loop():
            while not stop_event.wait(30):
                state.maybe_unload()

        threading.Thread(target=_idle_loop, daemon=True).start()

        def _handle_sig(_signum, _frame):
            stop_event.set()
            threading.Thread(target=server.shutdown, daemon=True).start()

        signal.signal(signal.SIGTERM, _handle_sig)
        signal.signal(signal.SIGINT, _handle_sig)
        try:
            server.serve_forever()
        finally:
            if os.path.exists(args.socket):
                try:
                    os.unlink(args.socket)
                except OSError:
                    pass

    if __name__ == "__main__":
        main()
    """
}
