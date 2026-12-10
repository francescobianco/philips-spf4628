# Original software manifest

Original Philips software for the SPF4628 (firmware upgrades, PC tools,
manuals) is not stored in this public repository: it is copyrighted.
This file lists each known file with its SHA-256, so anyone holding a copy
can check it is the right one (`make vault-verify DIR=...`).
Recovery instructions and alternate sources are recorded in [the diary](../DIARY.md).
The repository owner manages encrypted copies with `scripts/vault.sh`.

| file | version | size (bytes) | sha256 | source | notes |
|---|---|---|---|---|---|
| PhotoManager-CD3-setup.exe | 1.0.1.6 | 13040733 | 948f767ef0a419b8483f175d5759e7df428e7c1479d385d37b430db6d2daf8c7 | https://archive.org/details/philips-photo-frame-v-3.0 | PC installer, marketed as Photo Manager 1.1; ISO path /PhotoManager/setup.exe. [Alternate CD](https://archive.org/details/pf-edfu) verified byte-for-byte. Local copy verified; encrypted backup pending. |
| PPX2340 to unzip.zip | V1.21 (2014-03-05) | 29057164 | 9582cefad5ca33b0c6b715f9733321517b31a2d6c1a82104693b02422c07c5ef | https://s3.eu-central-1.amazonaws.com/public-files.philipsprojection.com/offline_updates/legacy/PPX2340+to+unzip.zip | Philips PicoPix PPX2340 projector, official update; reference for the Actions AM7X SDK, not SPF4628 firmware. Contains a Fun-Viewer installer (not extracted). |
| PPX2340_V1.21_20140305.bin | V1.21 | 87334912 | 09cf875684618c144231714510c468101379e431b8a6de16f85364772030da6b | inside the zip above | header `ActionsFirmware` / `UpdateVer:v1.12`; AM7531, Linux/MIPS; USB table 1de1:1101 + `artek`, `HS UDISK DEVICE`, `Actions AM7X DPF Device`. |
| SPF4628-fw1777-E1.06-verified.bin | 1777.0000 / F:E1.06 / U:U1.06 (2011) | 9880576 | e1f93535e330c31ead5c92834c7896abb793a00c731635121ae3c9a78256224c | read from the owner's frame over USB (ADFU B0 0b/0a), `scripts/dump-firmware.sh` x2 + `scripts/firmware-assemble.py` | header, file table and 69 files, every file checksum-verified; two independent dumps assemble to identical bytes. Raw dumps (77611008 bytes each): sha256 79fe0c2c…7e92 and 8c2e4638…7563. |
- `Philips_SPF46x8e-stock-test.BIN` (built by `scripts/make-upgrade.py build ... --ref`, not sent to the frame): 11535360 bytes, sha256 783c9474afea3039e06a3dc6c3a8c14bdc12931053219f1d8a5505f443ffe07d. Contains the original 1777.0000 firmware: kept out of the repo.
