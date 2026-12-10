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
