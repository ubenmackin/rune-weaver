// Rune Weaver Voice — Hash-pinned macOS ARM64 CPython 3.12 requirements for Whisper STT.
// Generated via scripts/generate_voice_lockfiles.sh (pip-compile --generate-hashes --strip-extras).

enum VoiceRequirementsSTT {
    static let entries: [String] = [
        "anyio==4.17.0"
            + " --hash=sha256:211f4001d0faeb9c51acbb0555f063aa074a1b19f93ae577af258c1a4b6db765",
        "certifi==2026.11.20"
            + " --hash=sha256:7422df25243767b9877031a2248cb14d09ddac9beee846f4cef3d5c9191d488f",
        "charset-normalizer==3.5.3"
            + " --hash=sha256:84356c7b7ddf090e3e4692cb99fc820e6189b5f6662ca7e8589f41095cc8efca"
            + " --hash=sha256:92bf85ecec3ad6374ae50d870bd1deb34de12bc1158b5fd09036d4c435c6f58c"
            + " --hash=sha256:96e268b0cbda016ac519513294fcd17032264085b600abaac58b93049477e132",
        "click==8.5.1"
            + " --hash=sha256:8bb5376d2006950386f8c6427613334a2acadc5f559cb80e638d00b4df957e37",
        "filelock==4.7.0"
            + " --hash=sha256:4683ff145006a0a568ae9ebcacedab5b7c36974ff1852beb8d24eb543b68769b",
        "fsspec==2026.9.0"
            + " --hash=sha256:8dd6e646e99ea382bd85f97a45e6b526a442d79423a7dc673f1e2756d05fcb5f",
        "h11==0.16.0"
            + " --hash=sha256:63cf8bbe7522de3bf65932fda1d9c2772064ffb3dae62d55932da54b31cb6c86",
        "hf-xet==1.8.2"
            + " --hash=sha256:64917f32e5e92494afec745d5cdaddf0cd9a3dbb7939eeb1b223c5a5e108457e",
        "httpcore2==2.18.4"
            + " --hash=sha256:e9f94085143ae194800c2bc0278a4be9e313cab3924ee456471f3fd05145cc4e",
        "httpx2==2.18.4"
            + " --hash=sha256:4927c24567c854a0dc8b36fdfad0c112145d201b6471da55e033bb12a1a7f689",
        "huggingface-hub==2.9.0"
            + " --hash=sha256:ef7a99c29ce9320f07957d608362496454dfaf1700d3e924d6a663ca762b3a35",
        "idna==3.22"
            + " --hash=sha256:31a31af1332d71003834bba75d6ace36b5c68932a27e803d745d3fb0e78988e4",
        "jinja2==3.1.6"
            + " --hash=sha256:85ece4451f492d0c13c5dd7c13a64681a86afae63a5f347908daf103ce6d2f67",
        "llvmlite==0.50.0"
            + " --hash=sha256:55f50a6b7c0b8de88b05d6bc407d70a60486ce024013997dc97e202bd187c75b",
        "markupsafe==3.0.4"
            + " --hash=sha256:0930db9bdc62d22944e10b066448bb65dc9abe9112880c7cab8da54db4284d5f",
        "mlx==0.33.0"
            + " --hash=sha256:974ab0b9e187299e15bae3d12faf7978d6980e062e4df0bceb66fdb7981144ce"
            + " --hash=sha256:a5bfc218a80489e212fbb80759775671f40faf520176df9369ee72070ef03b6f"
            + " --hash=sha256:ee09bb5d64c33fac8fbd19dbe3ce5af2f97eedd9bf1402ad0fda36cf6dc887f5",
        "mlx-metal==0.33.0"
            + " --hash=sha256:a9d7fdb8586e99280ab25e3d9b978a00951f8147e8f23e2cec54c85bbd299fb7"
            + " --hash=sha256:badd3decd5bbd9ddd905a6f35e5ac6111a72a43294acd0679b5414ab9dafc6e0"
            + " --hash=sha256:fa23fed91f314ab5582aafc3aef731d16b4f0ac311322363fa604817cdbaa193",
        "mlx-whisper==0.4.3"
            + " --hash=sha256:6b82b6597a994643a3e5496c7bc229a672e5ca308458455bfe276e76ae024489",
        "more-itertools==11.2.1"
            + " --hash=sha256:35a7377edd1dd6608dcb2cdf534ded55ea32d49448875ad042cd3f879fb1ded0",
        "mpmath==1.3.0"
            + " --hash=sha256:a0b2b9fe80bbcd81a6647ff13108738cfb482d481d826cc0e02f5b35e5c88d2c",
        "networkx==3.7"
            + " --hash=sha256:e3fd2c13a7814cee3746340d8d7f8598a67f16a58bf47fb7f8793fab6efca1b0",
        "numba==0.68.1"
            + " --hash=sha256:7de5e5d00e6c8967fc861be2a015eb8ad701ab3cf65d7f4a2c4d950990cf65d3",
        "numpy==2.5.5"
            + " --hash=sha256:a3856a97e48ed8371c680fb04120b99fbcc29f2076ebe6dc3deb34f77947c5ca"
            + " --hash=sha256:b96e9ee49ccbdb5676359f852a4497f7a9c5df6c377d8877f5330d6fd3ff42e4",
        "packaging==26.4"
            + " --hash=sha256:81383611a09c1bc0b08b76e0fd5829d7c6824c65b27a6aee339da133f4233ea2",
        "pyyaml==6.0.5"
            + " --hash=sha256:33484b3c959ab405a3b120f664b0d8eb6aeae302b4e3fe3eab0e558d9eac7b5c",
        "regex==2026.12.32"
            + " --hash=sha256:a38f1c4445c2920a20ebec55562eb4e23bc817ad0e3d3ae7f72480fea5b48c5f"
            + " --hash=sha256:b88819803f1b550f9c6eb0ab81c317db04e8c0dcbf90baad626290e19b631f23",
        "requests==2.34.2"
            + " --hash=sha256:2a0d60c172f83ac6ab31e4554906c0f3b3588d37b5cb939b1c061f4907e278e0",
        "scipy==1.18.1"
            + " --hash=sha256:7bbf207c4453ce1ad2e00b17313852b33310b83090c2311bdaf97f93c0380d12"
            + " --hash=sha256:e708533e8b2ae2497d65346538a7dcc92814410b25b81432eac66de0f2af8265",
        "setuptools==84.2.1"
            + " --hash=sha256:ca140b45d5325a9478f880e351484f62fef15f336462e449ca0c03c873d589c2",
        "sympy==1.14.0"
            + " --hash=sha256:e091cc3e99d2141a0ba2847328f5479b05d94a6635cb96148ccb3f34671bd8f5",
        "tiktoken==0.14.0"
            + " --hash=sha256:d6cebe67765569df3dafac8474e4eccf5c19d24140492567a5e58a11445732a4",
        "torch==2.9.1"
            + " --hash=sha256:c0d25d1d8e531b8343bea0ed811d5d528958f1dcbd37e7245bc686273177ad7e",
        "tqdm==4.70.2"
            + " --hash=sha256:5420da0446299e28e4ffacbf567e78f76c304202c830ce2d8333284137ec592e",
        "truststore==0.10.5"
            + " --hash=sha256:9aaaedaefaf06d8b206278cf8b5012bc897f485a874503501e12d776df78951c",
        "typing-extensions==4.16.0"
            + " --hash=sha256:481caa481374e813c1b176ada14e97f1f67a4539ce9cfeb3f350d78d6370c2e8",
        "urllib3==2.8.1"
            + " --hash=sha256:12e17a1ecf5a4b92c85b50e43c624b039033bf0ffadb98f77cd8e53fa57b0435"
    ]
}
