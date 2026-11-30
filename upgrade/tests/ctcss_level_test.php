<?php
require_once __DIR__ . '/lib/refuse_root.php';
// CTCSS_LEVEL is dBFS. Nothing here is published hotter than -20, or hotter
// than the level the stored value implies.
$root = dirname(__DIR__, 2);
require $root . '/includes/classes/PathGuard.php';
require $root . '/includes/classes/GpioMap.php';
require $root . '/includes/classes/SVXLink.php';

function fail($msg) {
	fwrite(STDERR, "FAIL: {$msg}\n");
	exit(1);
}

$expect = array(
	'' => '-24',
	'junk' => '-24',
	'0' => '-24',
	'-0' => '-24',
	'0.5' => '-47',
	'1' => '-40',
	'5' => '-27',
	'6.2' => '-25',
	'9' => '-24',
	'9.5' => '-24',
	'10' => '-24',
	'50' => '-24',
	'100' => '-24',
	'101' => '-24',
	'1e9' => '-24',
	'-6' => '-20',
	'-10' => '-20',
	'-20' => '-20',
	'-20.0001' => '-20.1',
	'-20.5' => '-20.5',
	'-24' => '-24',
	'-40' => '-40',
	'-46' => '-46',
	'-90' => '-90',
	'NAN' => '-24',
	'INF' => '-24',
	'-INF' => '-24',
	'1e-9' => '-220',
);

foreach ($expect as $stored => $want) {
	$got = SVXLink::ctcssLevelDbfs($stored);
	if ($got !== $want) {
		fail('ctcss ' . var_export($stored, true) . ' published ' . var_export($got, true) . ' expected ' . $want);
	}
	if ((float)$got > -20) {
		fail('ctcss ' . var_export($stored, true) . ' is hotter than -20');
	}
}
foreach (array(NAN, INF, -INF) as $special) {
	$got = SVXLink::ctcssLevelDbfs($special);
	if ($got !== '-24' || (float)$got > -20) {
		fail('non-finite CTCSS published ' . var_export($got, true));
	}
}
$ajax = file_get_contents($root . '/functions/ajax_db_update.php');
$pattern = '/^-(2[0-9]|[3-9][0-9])(\.[0-9])?\z/';
if (strpos($ajax, $pattern) === false) {
	fail('ajax txCtcssLevel check does not reject a trailing newline');
}
if (preg_match($pattern, "-24\n") === 1 || preg_match($pattern, "-24") !== 1) {
	fail('CTCSS ajax pattern accepted a trailing newline or rejected -24');
}
echo "ok: CTCSS levels stay at or quieter than -20 dBFS\n";
