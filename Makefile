# Philips SPF4628 frame toolkit.
.PHONY: help init diagnose diagnose-ro

help:
	@echo "make init         prepare this PC (tools, udev rules, access to the frame)"
	@echo "make diagnose     full check with read/write tests, log in logs/"
	@echo "make diagnose-ro  same, read-only and without the backup image"

init:
	@scripts/init.sh

diagnose:
	@scripts/diagnose.sh

diagnose-ro:
	@scripts/diagnose.sh --no-write --no-backup
