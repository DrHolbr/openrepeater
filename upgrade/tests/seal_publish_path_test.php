<?php
require_once __DIR__ . '/lib/refuse_root.php';
// Both publish paths must seal a capture-missing config. The probe is planted
// by the path itself, then the seal removes it. The asserts read the ini.
define('ORP_PUBLISH_LIB_ONLY', true);
$root = dirname(__DIR__, 2);
ob_start();
require $root . '/functions/svxlink_update.php';
ob_end_clean();
require $root . '/includes/classes/PathGuard.php';
require $root . '/includes/classes/GpioMap.php';
require $root . '/includes/classes/AudioMap.php';
require $root . '/includes/classes/SVXLink.php';

$tmp = getenv('ORP_TEST_TMPDIR');
if (!is_string($tmp) || $tmp === '') {
	fwrite(STDERR, "FAIL: ORP_TEST_TMPDIR is unset\n");
	exit(1);
}
putenv('ORP_BENCH_TEST_HARNESS=1');
putenv('ORP_SEAL_PROBE=1');
$asound = $tmp . '/seal-asound-' . getmypid();
if (!mkdir($asound, 0755, true) && !is_dir($asound)) {
	fwrite(STDERR, "FAIL: asound dir\n");
	exit(1);
}
file_put_contents($asound . '/cards', " 0 [Headphones     ]: test - test\n");
file_put_contents($asound . '/pcm', '');
putenv('ORP_PROC_ASOUND=' . $asound);

function fail($msg) {
	fwrite(STDERR, "FAIL: {$msg}\n");
	exit(1);
}

function ini_section($ini, $name) {
	if (!is_string($ini) || preg_match('/\[' . preg_quote($name, '/') . "\\]\n(.*?)(?:\n\\[|\\z)/s", $ini, $match) !== 1) {
		fail('generated config has no [' . $name . '] section');
	}
	return $match[1];
}

function assert_sealed($ini, $rxName, $logicName, $path) {
	$rx = ini_section($ini, $rxName);
	$logic = ini_section($ini, $logicName);
	if (strpos($rx, 'DTMF_DEC_TYPE=NONE') === false || strpos($rx, 'SEL5_DEC_TYPE=NONE') === false || strpos($rx, '1750_MUTING=0') === false || strpos($rx, 'IB_AFSK_ENABLE=0') === false || strpos($rx, 'OB_AFSK_ENABLE=0') === false || strpos($rx, 'SQL_DET=VOX') === false || strpos($rx, 'VOX_THRESH=32767') === false) {
		fail($path . ' left the RX section unsealed: ' . $rx);
	}
	if (strpos($rx, 'DTMF_SERIAL') !== false || strpos($rx, 'CTCSS_FQ') !== false) {
		fail($path . ' left DTMF_SERIAL or CTCSS_FQ in the RX section');
	}
	foreach (array('OPEN_ON_1750', 'OPEN_ON_SEL5', 'OPEN_ON_CTCSS', 'OPEN_ON_DTMF', 'CLOSE_ON_SEL5', 'SEL5_MACRO_RANGE', 'CTCSS_TO_TG') as $banned) {
		if (strpos($logic, $banned) !== false || strpos($rx, $banned) !== false) {
			fail($path . ' still contains ' . $banned);
		}
	}
}

$settings = array(
	'callSign' => 'W1AW',
	'txTailValueSec' => '1',
	'txTone' => '',
	'rxTone' => '',
	'repeaterDTMF_disable' => 'False',
	'ID_Short_Mode' => 'morse',
	'ID_Long_Mode' => 'disabled',
	'ID_Short_IntervalMin' => '10',
	'ID_Morse_WPM' => '20',
);
$ports = array(1 => array(
	'rxAudioDev' => 'alsa:plughw:0|0',
	'txAudioDev' => 'alsa:plughw:0|0',
	'rxMode' => 'cos',
	'rxGPIO' => '',
	'txGPIO' => '',
));
$repeater = new SVXLink($settings, $ports, array());
$repeaterConfig = array('GLOBAL' => array());
$repeaterConfig += $repeater->build_rx(1);
$repeaterConfig += $repeater->build_tx(1);
$repeaterConfig += $repeater->build_logic_repeater('ORP_RepeaterLogic_Port1', 1);
$repeaterConfig = orp_repeater_publish_config($repeater, $repeaterConfig);
assert_sealed($repeater->build_ini($repeaterConfig), 'RX_Port1', 'ORP_RepeaterLogic_Port1', 'repeater publish');

$simplex = new SVXLink($settings, $ports, array());
$simplexConfig = array('GLOBAL' => array());
$simplexConfig += $simplex->build_rx(1);
$simplexConfig += $simplex->build_tx(1);
$simplexConfig += $simplex->build_logic_simplex('ORP_SimplexLogic_Port1', 1, false);
$simplexConfig = orp_simplex_publish_config($simplex, $simplexConfig);
assert_sealed($simplex->build_ini($simplexConfig), 'RX_Port1', 'ORP_SimplexLogic_Port1', 'simplex publish');

$duplex = $tmp . '/seal-duplex-' . getmypid();
if (!mkdir($duplex, 0755, true) && !is_dir($duplex)) {
	fail('duplex asound dir');
}
file_put_contents($duplex . '/cards', " 0 [Headphones     ]: test - test\n");
file_put_contents($duplex . '/pcm', "00-00: test : test : playback 1 : capture 1\n");
putenv('ORP_PROC_ASOUND=' . $duplex);
$livePorts = array(1 => array(
	'rxAudioDev' => 'alsa:plughw:0|0',
	'txAudioDev' => 'alsa:plughw:0|0',
	'rxMode' => 'cos',
	'rxGPIO' => '17',
	'txGPIO' => '18',
	'rxGPIO_active' => 'high',
	'txGPIO_active' => 'high',
));
$live = new SVXLink($settings, $livePorts, array());
$liveConfig = array('GLOBAL' => array());
$liveConfig += $live->build_rx(1);
$liveConfig += $live->build_tx(1);
$liveConfig += $live->build_logic_repeater('ORP_RepeaterLogic_Port1', 1);
$liveConfig = orp_repeater_publish_config($live, $liveConfig);
$liveIni = $live->build_ini($liveConfig);
$liveRx = ini_section($liveIni, 'RX_Port1');
$liveLogic = ini_section($liveIni, 'ORP_RepeaterLogic_Port1');
$liveTx = ini_section($liveIni, 'TX_Port1');
if (strpos($liveTx, 'PTT_TYPE=GPIOD') === false) {
	fail('capture-present port did not keep GPIOD PTT: ' . $liveTx);
}
foreach (array('OPEN_ON_1750', 'OPEN_ON_SEL5', 'OPEN_ON_CTCSS', 'OPEN_ON_DTMF', 'CLOSE_ON_SEL5', 'SEL5_MACRO_RANGE', 'CTCSS_TO_TG') as $banned) {
	if (strpos($liveLogic, $banned) !== false || strpos($liveRx, $banned) !== false) {
		fail('capture-present port published ' . $banned);
	}
}
if (strpos($liveRx, 'DTMF_DEC_TYPE=INTERNAL') === false || strpos($liveRx, 'SQL_DET=GPIOD') === false || strpos($liveRx, 'DTMF_SERIAL') !== false) {
	fail('capture-present RX section was rewritten by the probe: ' . $liveRx);
}

echo "ok: both publish paths seal the generated capture-missing config\n";
echo "ok: a capture-present port keeps GPIOD PTT and publishes no OPEN_ON_* with the probe set\n";
