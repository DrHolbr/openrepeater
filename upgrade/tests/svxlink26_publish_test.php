<?php
require_once __DIR__ . '/lib/refuse_root.php';
// 26.05 publish keys: event handler prefix, GPIOD-free module list, dBFS CTCSS, DTMF power.
$root = dirname(__DIR__, 2);
require $root . '/includes/classes/PathGuard.php';
require $root . '/includes/classes/SVXLink.php';
$tmp = getenv('ORP_TEST_TMPDIR');
if (!is_string($tmp) || $tmp === '') {
	fwrite(STDERR, "FAIL: ORP_TEST_TMPDIR is unset\n");
	exit(1);
}
$fixture = rtrim($tmp, '/') . '/orp-svx26-' . getmypid();
putenv('ORP_BENCH_TEST_HARNESS=1');
putenv('ORP_ROOT=' . $fixture);
$_SERVER['DOCUMENT_ROOT'] = $root;

function fail($msg) {
	fwrite(STDERR, "FAIL: {$msg}\n");
	exit(1);
}

$settings = array(
	'callSign' => 'W1AW',
	'txTailValueSec' => '1',
	'txTone' => '100.0',
	'txCtcssLevel' => '9',
	'rxTone' => '100.0',
	'rxCtcssOpenThresh' => '10',
	'rxCtcssCloseThresh' => '5',
	'ID_Short_Mode' => 'morse',
	'ID_Long_Mode' => 'disabled',
	'ID_Short_IntervalMin' => '10',
	'ID_Long_IntervalMin' => '60',
	'ID_Morse_WPM' => '20',
	'ID_Short_IdentOnlyAfterTX' => 'False',
	'ID_Short_AppendMorse' => 'False',
	'ID_Long_AppendMorse' => 'False',
	'repeaterDTMF_disable' => 'False',
);
$ports = array(
	1 => array(
		'rxAudioDev' => 'alsa:plughw:0|0',
		'txAudioDev' => 'alsa:plughw:0|0',
		'rxMode' => 'cos',
		'rxGPIO' => '17',
		'txGPIO' => '18',
	),
);
$modules = array(
	array('moduleEnabled' => '1', 'svxlinkName' => 'AlertMode', 'svxlinkID' => '3', 'moduleKey' => '3'),
	array('moduleEnabled' => '0', 'svxlinkName' => 'Help', 'svxlinkID' => '1', 'moduleKey' => '1'),
);
$asound = $tmp . '/asound-svx26-' . getmypid();
if (!mkdir($asound, 0755, true) && !is_dir($asound)) {
	fail('asound');
}
file_put_contents($asound . '/cards', " 0 [Headphones     ]: test - test\n                      test\n");
file_put_contents($asound . '/pcm', "00-00: test : test : playback 1 : capture 1\n");
putenv('ORP_PROC_ASOUND=' . $asound);
$alertBuild = $fixture . '/var/www/openrepeater/modules/AlertMode';
if (!mkdir($alertBuild, 0755, true) && !is_dir($alertBuild)) {
	fail('AlertMode dir');
}
file_put_contents($alertBuild . '/build_config.php', "<?php\n\$module_config_array['Module'.\$cur_mod['svxlinkName']] = array(\n\t'NAME' => \$cur_mod['svxlinkName'],\n\t'ID' => \$cur_mod['svxlinkID'],\n\t'TIMEOUT' => '60',\n);\n");
$svx = new SVXLink($settings, $ports, $modules);
$logic = $svx->build_logic_repeater('ORP_RepeaterLogic_Port1', 1);
$section = $logic['ORP_RepeaterLogic_Port1'];
if (($section['EVENT_HANDLER'] ?? '') !== SVXLink::eventHandlerPath()) {
	fail('event handler was not taken from the install prefix');
}
if (strpos($section['EVENT_HANDLER'], '/usr/share/svxlink/events.tcl') === 0 && is_file('/usr/local/share/svxlink/events.tcl')) {
	fail('event handler stayed on /usr/share while /usr/local exists');
}
if (($section['MODULES'] ?? '') !== 'ModuleAlertMode') {
	fail('enabled Tcl module was not listed: ' . ($section['MODULES'] ?? ($section['#MODULES'] ?? '')));
}
$tx = $svx->build_tx(1);
if (($tx['TX_Port1']['CTCSS_LEVEL'] ?? '') !== '-24') {
	fail('legacy CTCSS level 9 was not published as -24 dBFS');
}
if (isset($tx['TX_Port1']['DTMF_TONE_PWR']) || ($tx['TX_Port1']['DTMF_DIGIT_PWR'] ?? '') !== '-15') {
	fail('DTMF power was not DTMF_DIGIT_PWR=-15');
}
$rx = $svx->build_rx(1);
if (isset($rx['RX_Port1']['DTMF_SERIAL'])) {
	fail('internal DTMF decoder wrote DTMF_SERIAL');
}
if (($rx['RX_Port1']['SQL_DET'] ?? '') !== 'CTCSS' || isset($rx['RX_Port1']['GPIO_SQL_PIN'])) {
	fail('CTCSS squelch still wrote a GPIO pin');
}
if (($rx['RX_Port1']['DTMF_DEC_TYPE'] ?? '') !== 'INTERNAL') {
	fail('present capture changed the DTMF decoder');
}
$kept = SVXLink::ctcssLevelDbfs('-18');
if ($kept !== '-20') {
	fail('a level hotter than -20 dBFS was published');
}
echo "ok: 26.05 event handler, modules, CTCSS dBFS, and DTMF keys\n";
