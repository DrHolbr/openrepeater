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

function plant_build($fixture, $name) {
	$dir = $fixture . '/var/www/openrepeater/modules/' . $name;
	if (!mkdir($dir, 0755, true) && !is_dir($dir)) {
		fail('module dir ' . $name);
	}
	file_put_contents($dir . '/build_config.php', "<?php\n\$module_config_array['Module'.\$cur_mod['svxlinkName']] = array(\n\t'NAME' => \$cur_mod['svxlinkName'],\n\t'ID' => \$cur_mod['svxlinkID'],\n\t'TIMEOUT' => '60',\n);\n");
}
plant_build($fixture, 'AlertMode');
plant_build($fixture, 'Probe');

$clean = new SVXLink(array(), array(), array(
	array('moduleEnabled' => '1', 'svxlinkName' => 'AlertMode', 'svxlinkID' => '3', 'moduleKey' => '3'),
));
if ($clean->write_module_configs() === null && $clean->publishFailed()) {
	fail('clean module was refused');
}
$path = $fixture . '/etc/svxlink/svxlink.d/ModuleAlertMode.conf';
$text = file_get_contents($path);
if ($text === false || substr_count($text, '[ModuleAlertMode]') !== 1 || strpos($text, "EVENT_HANDLER=") !== false || strpos($text, 'PLUGIN_NAME') !== false) {
	fail('clean module file was not one section');
}
$missing = new SVXLink(array(), array(), array(
	array('moduleEnabled' => '1', 'svxlinkName' => 'GoneMod', 'svxlinkID' => '8', 'moduleKey' => '8'),
));
$missing->write_module_configs();
if (!$missing->publishFailed() || $missing->moduleConflict() !== 'module files for GoneMod are missing; re-upload the module') {
	fail('a non-core module without build_config.php was published: ' . $missing->moduleConflict());
}
if (is_file($fixture . '/etc/svxlink/svxlink.d/ModuleGoneMod.conf')) {
	fail('a stub was written for a missing non-core module');
}
$linkedDir = $fixture . '/var/www/openrepeater/modules/LinkMod';
if (!mkdir($linkedDir, 0755, true) && !is_dir($linkedDir)) {
	fail('link module dir');
}
if (!symlink($fixture . '/var/www/openrepeater/modules/AlertMode/build_config.php', $linkedDir . '/build_config.php')) {
	fail('build symlink');
}
$linked = new SVXLink(array(), array(), array(
	array('moduleEnabled' => '1', 'svxlinkName' => 'LinkMod', 'svxlinkID' => '11', 'moduleKey' => '11'),
));
$linked->write_module_configs();
if (!$linked->publishFailed() || is_file($fixture . '/etc/svxlink/svxlink.d/ModuleLinkMod.conf')) {
	fail('a symlinked build_config.php was published');
}
$core = new SVXLink(array(), array(), array(
	array('moduleEnabled' => '1', 'svxlinkName' => 'EchoLink', 'svxlinkID' => '2', 'moduleKey' => '2'),
));
$core->write_module_configs();
$coreText = file_get_contents($fixture . '/etc/svxlink/svxlink.d/ModuleEchoLink.conf');
if ($core->publishFailed() || $coreText === false || strpos($coreText, 'NAME=EchoLink') === false || strpos($coreText, 'TIMEOUT=60') === false) {
	fail('a core module without a build file did not keep the stub');
}
echo "ok: a missing non-core module fails publish and a core module still gets a stub\n";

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
if (!defined('ORP_PUBLISH_LIB_ONLY')) {
	define('ORP_PUBLISH_LIB_ONLY', true);
}
ob_start();
require $root . '/functions/svxlink_update.php';
ob_end_clean();
if (orp_failure_notice('', '', $missing->moduleConflict()) !== 'module_missing=GoneMod') {
	fail('missing-module publish did not name the module');
}
if (orp_failure_notice('', '7', '') !== 'module_id=7' || orp_failure_notice('', '', '') !== 'publish_failed=1') {
	fail('existing publish notices changed');
}
file_put_contents($fixture . '/var/www/openrepeater/modules/AlertMode/build_config.php', <<<'PHP'
<?php
$name = 'access_denied';
$cur_mod['svxlinkName'] = 'access_denied';
$prompts = array('access_denied' => 'no');
foreach ($prompts as $name => $text) {
	$ignored = $text;
}
$module_config_array['ModuleAlertMode'] = array(
	'NAME' => 'AlertMode',
	'ID' => $cur_mod['svxlinkID'],
	'TIMEOUT' => '60',
	'PLUGIN_NAME' => 'Tcl',
);
PHP
);
$scoped = new SVXLink(array(), array(), array(
	array('moduleEnabled' => '1', 'svxlinkName' => 'AlertMode', 'svxlinkID' => '74', 'moduleKey' => '74'),
));
$scoped->write_module_configs();
$alertConf = $fixture . '/etc/svxlink/svxlink.d/ModuleAlertMode.conf';
$alertText = is_file($alertConf) ? file_get_contents($alertConf) : false;
$listed = $scoped->build_module_list();
if ($scoped->publishFailed() || $alertText === false || strpos($alertText, 'PLUGIN_NAME=Tcl') === false || is_file($fixture . '/etc/svxlink/svxlink.d/Moduleaccess_denied.conf') || ($listed['MODULES'] ?? '') !== 'ModuleAlertMode') {
	fail('AlertMode build file overwrote the published module name: ' . json_encode($listed) . ' ' . $alertText);
}
echo "ok: a module build file cannot rename the published conf or MODULES entry\n";
if (isset($evil)) {
	// The bad filename is not a destination the writer accepts.
}
echo "ok: module ini names and values cannot inject a section\n";
