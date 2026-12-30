#!/usr/bin/env bash
set -euo pipefail

# Regenerates Sources/RuneWeaverVoice/VoiceRequirementsSTT.swift and
# Sources/RuneWeaverVoice/VoiceRequirementsTTS.swift with full transitive
# SHA-256 hashes filtered for macOS ARM64 CPython 3.12 (no extras syntax).

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
TMP_DIR="$(mktemp -d)"
trap 'rm -rf "${TMP_DIR}"' EXIT

STT_PIN=$'mlx-whisper==0.4.3\ntorch==2.9.1'
TTS_PINS=$'mlx-audio==0.6.13\nsoundfile==0.12.1\nmisaki[en]==0.9.4\ntorch==2.9.1'

python3.12 -m venv "${TMP_DIR}/venv"
"${TMP_DIR}/venv/bin/pip" install --quiet --disable-pip-version-check pip-tools

printf "%s\n" "${STT_PIN}" > "${TMP_DIR}/stt.in"
printf "%s\n" "${TTS_PINS}" > "${TMP_DIR}/tts.in"
printf "%s\n%s\n" "${STT_PIN}" "${TTS_PINS}" > "${TMP_DIR}/all.in"

# Resolve a single combined graph first so shared transitive packages stay aligned.
"${TMP_DIR}/venv/bin/pip-compile" --generate-hashes --strip-extras --no-annotate --no-header --allow-unsafe \
  -o "${TMP_DIR}/all.txt" "${TMP_DIR}/all.in" > /dev/null
grep -E '^[a-zA-Z0-9._-]+==' "${TMP_DIR}/all.txt" | sed 's/ \\$//' > "${TMP_DIR}/constraints.txt"

"${TMP_DIR}/venv/bin/pip-compile" --generate-hashes --strip-extras --no-annotate --no-header --allow-unsafe \
  -c "${TMP_DIR}/constraints.txt" -o "${TMP_DIR}/stt.txt" "${TMP_DIR}/stt.in" > /dev/null
"${TMP_DIR}/venv/bin/pip-compile" --generate-hashes --strip-extras --no-annotate --no-header --allow-unsafe \
  -c "${TMP_DIR}/constraints.txt" -o "${TMP_DIR}/tts.txt" "${TMP_DIR}/tts.in" > /dev/null

python3.12 - "${TMP_DIR}" "${ROOT_DIR}" <<'PY'
import json, os, sys, urllib.request

tmp_dir, root_dir = sys.argv[1], sys.argv[2]

def parse_reqs(path):
    reqs, cur = {}, None
    with open(path) as f:
        for line in f:
            s = line.strip()
            if not s or s.startswith("#"):
                continue
            if "==" in s and not s.startswith("--hash="):
                name, ver = s.rstrip("\\").strip().split("==", 1)
                cur = (name, ver)
                reqs[cur] = []
            elif s.startswith("--hash=") and cur:
                reqs[cur].append(s.rstrip("\\").strip().split("=", 1)[1])
    return reqs

def is_darwin_arm64_py312(filename, py_ver="cp312"):
    fn = filename.lower()
    if not fn.endswith(".whl"):
        return False
    parts = fn[:-4].split("-")
    if len(parts) < 5:
        return False
    pytags, abitags, plattags = parts[-3].split("."), parts[-2].split("."), parts[-1].split(".")
    py_ok = (
        "py3" in pytags
        or "py2" in pytags
        or py_ver in pytags
        or ("abi3" in abitags and any(t.startswith("cp3") and (not t[3:].isdigit() or int(t[3:]) <= 12) for t in pytags))
    )
    plat_ok = any(p == "any" or ("macosx" in p and ("arm64" in p or "universal2" in p)) for p in plattags)
    return py_ok and plat_ok

def write_swift(in_path, out_path, title, enum_name):
    reqs = parse_reqs(in_path)
    entries = []
    for (name, ver), all_hashes in sorted(reqs.items(), key=lambda x: x[0][0].lower()):
        with urllib.request.urlopen(f"https://pypi.org/pypi/{name}/{ver}/json", timeout=20) as resp:
            data = json.load(resp)
        wheels, sdists = [], []
        for u in data.get("urls", []):
            sha = "sha256:" + u["digests"]["sha256"]
            if sha not in all_hashes:
                continue
            if u["packagetype"] == "bdist_wheel" and is_darwin_arm64_py312(u["filename"]):
                wheels.append(sha)
            elif u["packagetype"] == "sdist":
                sdists.append(sha)
        chosen = sorted(set(wheels)) or sorted(set(sdists))
        if not chosen:
            raise RuntimeError(f"No matching hash for {name}=={ver}")
        entries.append((f"{name}=={ver}", chosen))

    lines = [
        f"// Rune Weaver Voice — Hash-pinned macOS ARM64 CPython 3.12 requirements for {title}.",
        "// Generated via scripts/generate_voice_lockfiles.sh (pip-compile --generate-hashes --strip-extras).",
        "",
        f"enum {enum_name} {{",
        "    static let entries: [String] = [",
    ]
    for i, (spec, hashes) in enumerate(entries):
        item = [f'        "{spec}"']
        for h in hashes:
            item.append(f'            + " --hash={h}"')
        if i != len(entries) - 1:
            item[-1] += ","
        lines.extend(item)
    lines.extend(["    ]", "}"])
    with open(out_path, "w") as f:
        f.write("\n".join(lines) + "\n")
    print(f"Wrote {out_path} ({len(entries)} packages)")

write_swift(
    os.path.join(tmp_dir, "stt.txt"),
    os.path.join(root_dir, "Sources/RuneWeaverVoice/VoiceRequirementsSTT.swift"),
    "Whisper STT",
    "VoiceRequirementsSTT",
)
write_swift(
    os.path.join(tmp_dir, "tts.txt"),
    os.path.join(root_dir, "Sources/RuneWeaverVoice/VoiceRequirementsTTS.swift"),
    "Kokoro TTS",
    "VoiceRequirementsTTS",
)
PY
