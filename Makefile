# Philips SPF4628 frame toolkit.
.PHONY: help init diagnose diagnose-ro

help:
	@echo "make init         prepare this PC (tools, udev rules, access to the frame)"
	@echo "make diagnose     full check with read/write tests, log in logs/"
	@echo "make diagnose-ro  same, read-only and without the backup image"
	@echo "make vault-pack   encrypt firmware/originals/ for private storage"
	@echo "make vault-verify check original files against firmware/MANIFEST.md"

init:
	@scripts/init.sh

diagnose:
	@scripts/diagnose.sh

diagnose-ro:
	@scripts/diagnose.sh --no-write --no-backup

.PHONY: vault-pack vault-unpack vault-verify emulator
vault-pack:        ## encrypt firmware/originals/ (gpg, AES256)
	@scripts/vault.sh pack
vault-unpack:      ## make vault-unpack ARCHIVE=path.tar.gpg
	@scripts/vault.sh unpack "$(ARCHIVE)"
vault-verify:      ## check originals against firmware/MANIFEST.md
	@scripts/vault.sh verify $(DIR)

emulator:          ## preview the frame UI on http://127.0.0.1:12080/
	scripts/emulator.sh
