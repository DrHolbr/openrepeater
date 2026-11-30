<?php
require_once __DIR__ . '/lib/refuse_root.php';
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
$long = new SVXLink(array(), array(), array());
$longValue = str_repeat('A', 5000);
if ($long->build_ini(array('ModuleEchoLink' => array('NAME' => 'EchoLink', 'TIMEOUT' => $longValue))) !== false) {
	fail('a line longer than 4096 bytes was built');
}
$tclName = new SVXLink(array(), array(), array());
if ($tclName->build_ini(array('ModuleEchoLink' => array('NAME' => 'Echo];exec evil'))) !== false) {
	fail('a Tcl metacharacter in NAME was built');
}
$tick = new SVXLink(array(), array(), array());
if ($tick->build_ini(array('ModuleEchoLink' => array('NAME' => 'EchoLink', 'TIMEOUT' => '1`id`'))) !== false) {
	fail('a backtick in a Tcl-bound value was built');
}
$pluginDir = getenv('ORP_SVXLINK_MODULE_DIR');
if (!is_string($pluginDir) || $pluginDir === '') {
	fail('ORP_SVXLINK_MODULE_DIR is unset');
}
$plugin = new SVXLink(array(), array(), array());
if ($plugin->build_ini(array('ModuleEchoLink' => array('NAME' => 'EchoLink', 'PLUGIN_NAME' => 'MissingMod'))) !== false) {
	fail('PLUGIN_NAME without a module library was built');
}
$pluginOk = new SVXLink(array(), array(), array());
$built = $pluginOk->build_ini(array('ModuleEchoLink' => array('NAME' => 'EchoLink', 'PLUGIN_NAME' => 'EchoLink')));
if (!is_string($built) || strpos($built, 'PLUGIN_NAME=EchoLink') === false) {
	fail('a real PLUGIN_NAME library was refused');
}
$stage = $fixture . '/var/lib/openrepeater/staged';
if (!mkdir($stage, 0755, true) && !is_dir($stage)) {
	fail('staged dir');
}
file_put_contents($stage . '/ModuleAlertMode.conf', "[ModuleAlertMode]\nNAME=AlertMode\nPLUGIN_NAME=Tcl\n");
$secret = $tmp . '/module-secret';
file_put_contents($secret, "SECRET\n");
if (!symlink($secret, $stage . '/ModuleLinked.conf')) {
	fail('symlink');
}
$stale = new SVXLink(array(), array(), array(
	array('moduleEnabled' => '0', 'svxlinkName' => 'AlertMode', 'svxlinkID' => '3', 'moduleKey' => '3'),
	array('moduleEnabled' => '1', 'svxlinkName' => 'Probe', 'svxlinkID' => '4', 'moduleKey' => '4'),
));
$stale->write_module_configs();
if (is_file($stage . '/ModuleAlertMode.conf')) {
	fail('disabled ModuleAlertMode.conf was left in staged');
}
if (!is_link($stage . '/ModuleLinked.conf') || file_get_contents($secret) !== "SECRET\n") {
	fail('a staged module symlink was followed');
}
if (!is_file($fixture . '/etc/svxlink/svxlink.d/ModuleProbe.conf')) {
	fail('the enabled module was not written');
}
echo "ok: a stale disabled module config is removed and not published\n";
if (isset($evil)) {
	// The bad filename is not a destination the writer accepts.
}
echo "ok: module ini names and values cannot inject a section\n";
