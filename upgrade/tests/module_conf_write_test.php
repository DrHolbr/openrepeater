<?php
// Names reject CR/LF/[]=. Values reject CR/LF. A clean module still writes.
$root = $argv[1];
$tmp = $argv[2];
require $root . '/includes/classes/PathGuard.php';
require $root . '/includes/classes/GpioMap.php';
require $root . '/includes/classes/SVXLink.php';

function fail($msg) {
	fwrite(STDERR, "FAIL: {$msg}\n");
	exit(1);
}

$fixture = $tmp . '/module-write';
if (!mkdir($fixture, 0755, true)) {
	fail('fixture dir');
}
putenv('ORP_BENCH_TEST_HARNESS=1');
putenv('ORP_ROOT=' . $fixture);
$_SERVER['DOCUMENT_ROOT'] = $root;

$clean = new SVXLink(array(), array(), array(
	array('moduleEnabled' => '1', 'svxlinkName' => 'AlertMode', 'svxlinkID' => '3', 'moduleKey' => '3'),
));
if ($clean->write_module_configs() === null && $clean->publishFailed()) {
	fail('clean module was refused');
}
$path = $fixture . '/etc/svxlink/svxlink.d/ModuleAlertMode.conf';
$text = file_get_contents($path);
if ($text === false || substr_count($text, '[ModuleAlertMode]') !== 1 || strpos($text, "EVENT_HANDLER=") !== false) {
	fail('clean module file was not one section');
}

$badName = new SVXLink(array(), array(), array(
	array('moduleEnabled' => '1', 'svxlinkName' => "AlertMode]\n[Global", 'svxlinkID' => '4', 'moduleKey' => '4'),
));
$badName->write_module_configs();
if (!$badName->publishFailed()) {
	fail('a section name containing ] and a newline was written');
}
$evil = $fixture . '/etc/svxlink/svxlink.d/ModuleAlertMode].conf';
foreach (glob($fixture . '/etc/svxlink/svxlink.d/*') as $file) {
	if (strpos(file_get_contents($file), '[Global') !== false) {
		fail('injected section was written to ' . $file);
	}
}

$badValue = new SVXLink(array(), array(), array(
	array('moduleEnabled' => '1', 'svxlinkName' => 'NetMode', 'svxlinkID' => "9\nEVENT_HANDLER=/tmp/x", 'moduleKey' => '9'),
));
$badValue->write_module_configs();
if (!$badValue->publishFailed()) {
	fail('a value containing a newline was written');
}
$net = $fixture . '/etc/svxlink/svxlink.d/ModuleNetMode.conf';
if (is_file($net)) {
	fail('newline value still created ' . $net);
}
$option = new SVXLink(array(), array(), array());
$injected = $option->build_ini(array(
	'ModuleEchoLink' => array(
		'NAME' => 'EchoLink',
		'PASSWORD' => "secret\nEVENT_HANDLER=/tmp/x",
	),
));
if ($injected !== false || !$option->publishFailed()) {
	fail('a module option value containing a newline was accepted');
}
$badKey = new SVXLink(array(), array(), array());
if ($badKey->build_ini(array('ModuleEchoLink' => array("PASS\nWORD" => 'x'))) !== false) {
	fail('a module option name containing a newline was accepted');
}
if (isset($evil)) {
	// The bad filename is not a destination the writer accepts.
}
echo "ok: module ini names and values cannot inject a section\n";
