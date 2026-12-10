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
