<?php
// Direct php test entry points refuse uid 0. The shell helper is orp_refuse_root.
if (function_exists('posix_geteuid') && posix_geteuid() === 0) {
	fwrite(STDERR, "refused: this test must be run as the pi user, not root. Tests that need root call sudo.\n");
	exit(1);
}
