<?php
require_once __DIR__ . '/lib/refuse_root.php';
// The courtesy page, the installer seed, and the publisher read one library.
$root = $argv[1];
require $root . '/includes/classes/AudioFiles.php';
$listed = AudioFiles::installedLibrary('courtesy_tones');
$installer = file_get_contents($root . '/upgrade/install-orp-ui.sh');
$helper = file_get_contents($root . '/install/scripts/orp_helper');
$publisher = '/var/www/openrepeater/sounds/courtesy_tones/';
if ($listed !== '/var/www/openrepeater/sounds/courtesy_tones') {
	fwrite(STDERR, "FAIL: listed library is {$listed}\n");
	exit(1);
}
if ($installer === false || strpos($installer, 'dest="$web/sounds/courtesy_tones"') === false) {
	fwrite(STDERR, "FAIL: installer does not seed the listed library\n");
	exit(1);
}
if ($helper === false || strpos($helper, $publisher) === false) {
	fwrite(STDERR, "FAIL: courtesy publisher does not read the listed library\n");
	exit(1);
}
if (strpos($helper, '/var/lib/openrepeater/sounds/courtesy_tones/') !== false) {
	fwrite(STDERR, "FAIL: courtesy publisher still reads /var/lib\n");
	exit(1);
}
$tcl = file_get_contents($root . '/functions/svxlink_update_functions/tcl_courtesy_tones.php');
$svx = file_get_contents($root . '/includes/classes/SVXLink_TCL.php');
$play = '/usr/local/share/svxlink/sounds/courtesy_tones/';
if ($tcl === false || $svx === false || strpos($tcl, $play) === false || strpos($svx, $play) === false) {
	fwrite(STDERR, "FAIL: courtesy playFile is not the published share path\n");
	exit(1);
}
if (strpos($tcl, '/var/lib/openrepeater/sounds/') !== false || strpos($svx, '/var/lib/openrepeater/sounds/') !== false) {
	fwrite(STDERR, "FAIL: courtesy tone writers still use /var/lib\n");
	exit(1);
}
echo "ok: the courtesy page lists the installer seed directory\n";
