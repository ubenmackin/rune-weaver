// Rune Weaver Voice — Hash-pinned macOS ARM64 CPython 3.12 requirements for Kokoro TTS.
// Generated via scripts/generate_voice_lockfiles.sh (pip-compile --generate-hashes --strip-extras).

enum VoiceRequirementsTTS {
    static let entries: [String] = [
        "addict==2.4.0"
            + " --hash=sha256:249bb56bbfd3cdc2a004ea0ff4c2b6ddc84d53bc2194761636eb314d5cfa5dfc",
        "annotated-doc==0.0.7"
            + " --hash=sha256:6bc31bbbec6dfaaedc1676dbc11dbda96fe22a2b5c400e9ebad113fec44a9dc6",
        "annotated-types==0.9.0"
            + " --hash=sha256:aaec44242fa1ca64010f6ee8b9f5c19108ad9d0ffed1bdf51a6676c639261ed0",
        "anyio==4.17.0"
            + " --hash=sha256:211f4001d0faeb9c51acbb0555f063aa074a1b19f93ae577af258c1a4b6db765",
        "attrs==26.1.0"
            + " --hash=sha256:c647aa4a12dfbad9333ca4e71fe62ddc36f4e63b2d260a37a8b83d2f043ac309",
        "babel==2.19.0"
            + " --hash=sha256:6d49734aed1d595b2c065d012174df8c83964692f26fc461702281634dd7555b",
        "blis==1.3.4"
            + " --hash=sha256:64021c3cd4b4ee4f80de607750cecc978cd3aa52cf2bc60ceec4c678dd8767ff",
        "catalogue==2.0.10"
            + " --hash=sha256:58c2de0020aa90f4a2da7dfad161bf7b3b054c86a5f09fcedc0b2b740c109a9f",
        "certifi==2026.11.20"
            + " --hash=sha256:7422df25243767b9877031a2248cb14d09ddac9beee846f4cef3d5c9191d488f",
        "cffi==2.1.1"
            + " --hash=sha256:f81b3b8f3d4e343550fa4baa0e479bba9f2d29ce9c2e9b51d1ce1718d7442fcf",
        "charset-normalizer==3.5.3"
            + " --hash=sha256:84356c7b7ddf090e3e4692cb99fc820e6189b5f6662ca7e8589f41095cc8efca"
            + " --hash=sha256:92bf85ecec3ad6374ae50d870bd1deb34de12bc1158b5fd09036d4c435c6f58c"
            + " --hash=sha256:96e268b0cbda016ac519513294fcd17032264085b600abaac58b93049477e132",
        "click==8.5.1"
            + " --hash=sha256:8bb5376d2006950386f8c6427613334a2acadc5f559cb80e638d00b4df957e37",
        "cloudpathlib==0.26.0"
            + " --hash=sha256:abcd7f54bcbb2fbb79c0e96b79241f08866760aee6276586882b3558672d571b",
        "cloudpickle==3.1.3"
            + " --hash=sha256:1654f4f18e416447210a63c5c25a135d65a292156aa5fa519dfa4baf7726dddb",
        "confection==1.3.4"
            + " --hash=sha256:6c2e1ae87de7d989a79bdb62977eb9c43c28fb3371f3462492667eb0520e6796",
        "csvw==5.0.0"
            + " --hash=sha256:42f9880994fcfa4b6698239d08093a257c42785c9ef6c43c7636bc0a4b8c4397",
        "curated-tokenizers==0.0.10"
            + " --hash=sha256:6da08827cbf28f5b8d37ecfdd26c027be99d5fac2d2dc2d03a611c7ce294c1af",
        "curated-transformers==0.1.1"
            + " --hash=sha256:d716063d73d803c6925d2dab56fde9b9ab8e89e663c2c0587804944ba488ff01",
        "cymem==2.0.16"
            + " --hash=sha256:e6387124e0d80bf5e6edbe55d01a56e311c191c63178f9d0dfddc4ce2dc9d31f",
        "dlinfo==2.0.0"
            + " --hash=sha256:b32cc18e3ea67c0ca9ca409e5b41eed863bd1363dbc9dd3de90fedf11b61e7bc",
        "docopt==0.6.2"
            + " --hash=sha256:49b3a825280bd66b3aa83585ef59c4a8c82f2c8a522dbe754a8bc8d08c85c491",
        "espeakng-loader==0.2.4"
            + " --hash=sha256:d27cdca31112226e7299d8562e889d3e38a1e48055c9ee381b45d669072ee59f",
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
        "isodate==0.7.2"
            + " --hash=sha256:28009937d8031054830160fce6d409ed342816b543597cece116d966c6d99e15",
        "jinja2==3.1.6"
            + " --hash=sha256:85ece4451f492d0c13c5dd7c13a64681a86afae63a5f347908daf103ce6d2f67",
        "joblib==1.6.0"
            + " --hash=sha256:3dbbf9f6e4b592a2357b854608e980fe6390d131d7a82f011a377ef2ebef7aba",
        "jsonschema==4.26.0"
            + " --hash=sha256:d489f15263b8d200f8387e64b4c3a75f06629559fb73deb8fdfb525f2dab50ce",
        "jsonschema-specifications==2025.9.1"
            + " --hash=sha256:98802fee3a11ee76ecaca44429fda8a41bff98b00a0f2838151b113f210cc6fe",
        "kernels==0.19.3"
            + " --hash=sha256:8f2bcbc0bae608f8b768fbccf95c5ecdb083c13fc5146a83d3df6f2a08048b38",
        "language-tags==1.3.2"
            + " --hash=sha256:f4feb5034ae57205b80e6dbfbe5efebe03e5f07278579bf9510a05968a377453",
        "markdown-it-py==4.4.0"
            + " --hash=sha256:54aabf22be5c222fb6267aa11bed4c616658c7cee1ba0dc9bd87a1e3258395ad",
        "markupsafe==3.0.4"
            + " --hash=sha256:0930db9bdc62d22944e10b066448bb65dc9abe9112880c7cab8da54db4284d5f",
        "mdurl==0.1.2"
            + " --hash=sha256:84008a41e51615a49fc9966191ff91509e3c40b939176e643fd50a5c2196b8f8",
        "miniaudio==1.73"
            + " --hash=sha256:cbce1b8d95c20781d161c229ae8d7f5b6bbc649cd1b2c72823f9f2c883787a8e",
        "misaki==0.9.4"
            + " --hash=sha256:90e2eeb169786c014c429e5058d2ea6bcd02d651f2a24450ba6c9ffc0f8da15a",
        "mlx==0.33.0"
            + " --hash=sha256:974ab0b9e187299e15bae3d12faf7978d6980e062e4df0bceb66fdb7981144ce"
            + " --hash=sha256:a5bfc218a80489e212fbb80759775671f40faf520176df9369ee72070ef03b6f"
            + " --hash=sha256:ee09bb5d64c33fac8fbd19dbe3ce5af2f97eedd9bf1402ad0fda36cf6dc887f5",
        "mlx-audio==0.6.13"
            + " --hash=sha256:2d559691548c70a1460f9308ba44cf8c4d2d3c7bf6fbfca81d32b774f6915a12",
        "mlx-metal==0.33.0"
            + " --hash=sha256:a9d7fdb8586e99280ab25e3d9b978a00951f8147e8f23e2cec54c85bbd299fb7"
            + " --hash=sha256:badd3decd5bbd9ddd905a6f35e5ac6111a72a43294acd0679b5414ab9dafc6e0"
            + " --hash=sha256:fa23fed91f314ab5582aafc3aef731d16b4f0ac311322363fa604817cdbaa193",
        "mpmath==1.3.0"
            + " --hash=sha256:a0b2b9fe80bbcd81a6647ff13108738cfb482d481d826cc0e02f5b35e5c88d2c",
        "murmurhash==1.0.16"
            + " --hash=sha256:14be1d88e9cad035117a689413a9f2503fc44b92894174d0bc5da850938aa433",
        "networkx==3.7"
            + " --hash=sha256:e3fd2c13a7814cee3746340d8d7f8598a67f16a58bf47fb7f8793fab6efca1b0",
        "num2words==0.5.14"
            + " --hash=sha256:1c8e5b00142fc2966fd8d685001e36c4a9911e070d1b120e1beb721fa1edb33d",
        "numpy==2.5.5"
            + " --hash=sha256:a3856a97e48ed8371c680fb04120b99fbcc29f2076ebe6dc3deb34f77947c5ca"
            + " --hash=sha256:b96e9ee49ccbdb5676359f852a4497f7a9c5df6c377d8877f5330d6fd3ff42e4",
        "packaging==26.4"
            + " --hash=sha256:81383611a09c1bc0b08b76e0fd5829d7c6824c65b27a6aee339da133f4233ea2",
        "phonemizer-fork==3.3.2"
            + " --hash=sha256:97305c76f4183b3825dae8f4c032265fe78c9946ce58c47d4b62161349264b74",
        "preshed==3.0.16"
            + " --hash=sha256:ad62ecf0e019ba45a459a0dd9a7d921bd713bcccdc31275dac3d5d8b37e4540e",
        "pycparser==3.12"
            + " --hash=sha256:a076f3f489b39b43ed13563a1dafe42447445bec2e294154ec5c57fcdda4c85e",
        "pydantic==2.14.4"
            + " --hash=sha256:653a2ad9f6d8858529c77c72717d0ea991d6c6837fe683246b2f4b2bbfc3fadc",
        "pydantic-core==2.50.5"
            + " --hash=sha256:a9bcf23628860d5a90cacdc188ee3b7d0547a38eb985214f03e7002a6ca0e558",
        "pygments==2.21.1"
            + " --hash=sha256:25abec17e464ad42ce80606a0f2f9d9097c59868e168ec41f28620c1d74f15e6",
        "pyparsing==3.3.4"
            + " --hash=sha256:908d480b884e4c8418067f47abf4c4a90ac920b2b4e9436d6ca18080337b2dac",
        "python-dateutil==4.0.0"
            + " --hash=sha256:a5e246f79eb80475e691bf93862cead98decd8a498cf53ba0516fcdc0f50dc1c",
        "pyyaml==6.0.5"
            + " --hash=sha256:33484b3c959ab405a3b120f664b0d8eb6aeae302b4e3fe3eab0e558d9eac7b5c",
        "rdflib==7.6.0"
            + " --hash=sha256:30c0a3ebf4c0e09215f066be7246794b6492e054e782d7ac2a34c9f70a15e0dd",
        "referencing==0.37.0"
            + " --hash=sha256:381329a9f99628c9069361716891d34ad94af76e461dcb0335825aecc7692231",
        "regex==2026.12.32"
            + " --hash=sha256:a38f1c4445c2920a20ebec55562eb4e23bc817ad0e3d3ae7f72480fea5b48c5f"
            + " --hash=sha256:b88819803f1b550f9c6eb0ab81c317db04e8c0dcbf90baad626290e19b631f23",
        "requests==2.34.2"
            + " --hash=sha256:2a0d60c172f83ac6ab31e4554906c0f3b3588d37b5cb939b1c061f4907e278e0",
        "rfc3986==1.5.0"
            + " --hash=sha256:a86d6e1f5b1dc238b218b012df0aa79409667bb209e58da56d0b94704e712a97",
        "rich==15.0.0"
            + " --hash=sha256:33bd4ef74232fb73fe9279a257718407f169c09b78a87ad3d296f548e27de0bb",
        "rpds-py==2026.12.2"
            + " --hash=sha256:ec4cec6f2b708358e6312308022fcd501cd65112ec06a7d561f8a954e9b8f6cf",
        "safetensors==0.8.0"
            + " --hash=sha256:c80201d22cbf405b80647a60ada77bba06c8fba2da2743ba1e89cdcc39a81f25",
        "scipy==1.18.1"
            + " --hash=sha256:7bbf207c4453ce1ad2e00b17313852b33310b83090c2311bdaf97f93c0380d12"
            + " --hash=sha256:e708533e8b2ae2497d65346538a7dcc92814410b25b81432eac66de0f2af8265",
        "segments==2.4.0"
            + " --hash=sha256:4021dc67f201cc03c864c74c618bdb163b1af629da3040babbaa37d8813f3db0",
        "sentencepiece==0.2.3"
            + " --hash=sha256:9b39b16b889c9d3be4f00f1a0a4283ee81ad8af745d48023e5ab18c724019c08",
        "setuptools==84.2.1"
            + " --hash=sha256:ca140b45d5325a9478f880e351484f62fef15f336462e449ca0c03c873d589c2",
        "shellingham==1.5.4"
            + " --hash=sha256:7ecfff8f2fd72616f7481040475a65b2bf8af90a56c89140852d1120324e8686",
        "smart-open==10.1.0"
            + " --hash=sha256:7a264667e66cf0f81b58c20541b79934018c5eb6044d9cef0a2fee619e6a7eb5",
        "sounddevice==0.5.6"
            + " --hash=sha256:de099612311ad81e55d31ccbd83f43ea6bf4d87b48f9b6ea55a1fbcde0eee4e0"
            + " --hash=sha256:e3aef00ad8b1d1740eb66d9a7671eab88a4d2b8fa4ab33498d742e63b65c309c",
        "soundfile==0.12.1"
            + " --hash=sha256:828a79c2e75abab5359f780c81dccd4953c45a2c4cd4f05ba3e233ddf984b882"
            + " --hash=sha256:bceaab5c4febb11ea0554566784bcf4bc2e3977b53946dda2b12804b4fe524a8",
        "spacy==3.8.21"
            + " --hash=sha256:11e568d2d6bd293ae05ae9539922a730e3ba5a59e136cf68e0b71c55062de3c4",
        "spacy-curated-transformers==0.3.1"
            + " --hash=sha256:503559b6a1d6e44ec2c978e18ed871ce5c3d56871dc9216c0e1523428204e610",
        "spacy-legacy==3.0.12"
            + " --hash=sha256:476e3bd0d05f8c339ed60f40986c07387c0a71479245d6d0f4298dbd52cda55f",
        "spacy-loggers==1.0.5"
            + " --hash=sha256:196284c9c446cc0cdb944005384270d775fdeaf4f494d8e269466cfa497ef645",
        "srsly==2.5.6"
            + " --hash=sha256:f83c773e94bed633463b966b720c1f998c23959d41f34f95059ea81f9aff3b1d",
        "sympy==1.14.0"
            + " --hash=sha256:e091cc3e99d2141a0ba2847328f5479b05d94a6635cb96148ccb3f34671bd8f5",
        "termcolor==3.4.0"
            + " --hash=sha256:eacb73868bc126e423bce347b91a8bbe437851dd2ac6adaf917bfcb087b44d76",
        "thinc==10.0.0"
            + " --hash=sha256:eb15f97529d3c50303f5c58bf87a85fe59d20e892b1303616ee0a3b93aa5db0a",
        "tokenizers==0.23.3"
            + " --hash=sha256:68649e97d5b43c44c031d8d848874a6eecae8f8fe40ea989aa777a5a83aca716",
        "tomlkit==0.15.3"
            + " --hash=sha256:a83ce6de3b648e68dd9b50aabadad749ba823eb58b1d026f3c0a283c4767a9c1",
        "torch==2.9.1"
            + " --hash=sha256:c0d25d1d8e531b8343bea0ed811d5d528958f1dcbd37e7245bc686273177ad7e",
        "tqdm==4.70.2"
            + " --hash=sha256:5420da0446299e28e4ffacbf567e78f76c304202c830ce2d8333284137ec592e",
        "transformers==5.27.1"
            + " --hash=sha256:fa82934c056b7cbec8f5db14b2a9ed6ea80ca9e61594f35e434ce208ed5f3ca8",
        "truststore==0.10.5"
            + " --hash=sha256:9aaaedaefaf06d8b206278cf8b5012bc897f485a874503501e12d776df78951c",
        "typer==0.34.0"
            + " --hash=sha256:68f2838437a9b34d51124d1959c34980bb04f7bd572741a870f400cf57437188",
        "typing-extensions==4.16.0"
            + " --hash=sha256:481caa481374e813c1b176ada14e97f1f67a4539ce9cfeb3f350d78d6370c2e8",
        "typing-inspection==0.4.5"
            + " --hash=sha256:bc210535442b39e1bf2805e0c7a17dfd6a4ace760c84c7f7d16245d23a6b1c39",
        "tzdata==2026.6"
            + " --hash=sha256:0a10eec6e13ef16b627fabed9a5f2ba61a62b1c67f327305f4e7e412a70b4aec",
        "uritemplate==4.2.0"
            + " --hash=sha256:962201ba1c4edcab02e60f9a0d3821e82dfc5d2d6662a21abd533879bdb8a686",
        "urllib3==2.8.1"
            + " --hash=sha256:12e17a1ecf5a4b92c85b50e43c624b039033bf0ffadb98f77cd8e53fa57b0435",
        "wasabi==1.1.3"
            + " --hash=sha256:f76e16e8f7e79f8c4c8be49b4024ac725713ab10cd7f19350ad18a8e3f71728c",
        "weasel==1.1.0"
            + " --hash=sha256:032e1df5a2d017689bbf1bc8e39cb33b521ea6eabf1f4c324ed02fcd961da884",
        "wrapt==2.5.2"
            + " --hash=sha256:61eb54e9540ea522c2c4752a57549a83d3c67e6704ed708403d28e067aaf90f0"
            + " --hash=sha256:e57d79e3338b3cecee1dd80d6ef8f945f8ea7b92f0d8d5591f840ffa0afc14dc"
    ]
}
