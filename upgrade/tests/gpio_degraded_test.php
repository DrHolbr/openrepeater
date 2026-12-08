<?php
require_once __DIR__ . '/lib/refuse_root.php';
// A missing MCP23017 publishes PTT as NONE and does not change the database.
$root = dirname(__DIR__, 2);
$tmp = getenv('ORP_TEST_TMPDIR');
if (!is_string($tmp) || $tmp === '') {
	fwrite(STDERR, "FAIL: ORP_TEST_TMPDIR is unset\n");
	exit(1);
}
require $root . '/includes/classes/PathGuard.php';
require $root . '/includes/classes/GpioMap.php';
require $root . '/includes/classes/SVXLink.php';

function fail($msg) {
	fwrite(STDERR, "FAIL: {$msg}\n");
	exit(1);
}

function standin_port($dev, $base) {
	if (!is_string($dev) || preg_match('/^udp:127\.0\.0\.1:(\d+)$/', $dev, $match) !== 1) {
		return null;
	}
	$port = (int) $match[1];
	if ($port < $base + 1 || $port > $base + 200) {
		return null;
	}
	return $port;
}

function ini_section($ini, $name) {
	if (!is_string($ini) || preg_match('/\[' . preg_quote($name, '/') . "\\]\n(.*?)(?:\n\\[|\\z)/s", $ini, $match) !== 1) {
		fail('generated config has no [' . $name . '] section');
	}
	return $match[1];
}

function plant_chip($class, $name, $dev, $label, $base, $ngpio, $devname) {
	$dir = $class . '/devices/' . $dev;
	if (!mkdir($dir, 0755, true) && !is_dir($dir)) {
		fail('mkdir ' . $dir);
	}
	file_put_contents($dir . '/label', $label . "\n");
	file_put_contents($dir . '/base', $base . "\n");
	file_put_contents($dir . '/ngpio', $ngpio . "\n");
	file_put_contents($dir . '/devname', $devname . "\n");
	if (!symlink('devices/' . $dev, $class . '/' . $name)) {
		fail('symlink ' . $name);
	}
}

$sys = $tmp . '/gpio-degraded-' . getmypid();
$with = $sys . '-mcp';
plant_chip($sys, 'gpiochip512', 'soc', 'pinctrl-bcm2835', '512', '54', 'gpiochip0');
plant_chip($with, 'gpiochip512', 'soc', 'pinctrl-bcm2835', '512', '54', 'gpiochip0');
plant_chip($with, 'gpiochip600', 'mcp', 'mcp23017', '600', '16', 'gpiochip2');
putenv('ORP_GPIO_SYSFS=' . $sys);

function plant_asound($dir, $pcm, $cards = null) {
	if (!mkdir($dir, 0755, true) && !is_dir($dir)) {
		fail('asound ' . $dir);
	}
	if ($cards === null) {
		$cards = " 0 [Headphones     ]: test - test\n                      test\n";
	}
	file_put_contents($dir . '/cards', $cards);
	file_put_contents($dir . '/pcm', $pcm);
}

$duplex = $tmp . '/asound-duplex-' . getmypid();
$playbackOnly = $tmp . '/asound-play-' . getmypid();
$captureOnly = $tmp . '/asound-cap-' . getmypid();
$noCard = $tmp . '/asound-none-' . getmypid();
plant_asound($duplex, "00-00: test : test : playback 1 : capture 1\n");
plant_asound($playbackOnly, "00-00: test : test : playback 1\n");
plant_asound($captureOnly, "00-00: test : test : capture 1\n");
plant_asound($noCard, "", "");
putenv('ORP_PROC_ASOUND=' . $duplex);

$settings = array(
	'callSign' => 'W1AW',
	'txTailValueSec' => '1',
	'txTone' => '',
	'rxTone' => '',
	'txCtcssLevel' => '',
);
$ports = array(
	1 => array(
		'rxAudioDev' => 'alsa:plughw:0|0',
		'txAudioDev' => 'alsa:plughw:0|0',
		'rxMode' => 'cos',
		'rxGPIO' => '26',
		'txGPIO' => '498',
		'rxTone' => '',
	),
);
$db = $tmp . '/degraded.db';
if (!copy($root . '/install/sql/openrepeater.db', $db)) {
	fail('db copy');
}
$sqlite = new SQLite3($db);
$sqlite->exec("UPDATE ports SET rxGPIO=26, txGPIO=498, rxMode='cos' WHERE portNum=1");
$before = $sqlite->querySingle("SELECT rxGPIO || ',' || txGPIO || ',' || portLabel FROM ports WHERE portNum=1");
$sqlite->close();

$rows = GpioMap::degradedFunctions($ports, array(array('gpio_num' => '499', 'active' => 'high')));
$names = array();
foreach ($rows as $row) {
	$names[] = $row['function'] . ' ' . $row['pin'];
}
if (!in_array('PTT 498', $names, true) || !in_array('GPIO 499', $names, true) || in_array('COS 26', $names, true)) {
	fail('degraded functions were ' . implode(',', $names));
}
$svx = new SVXLink($settings, $ports, array());
$tx = $svx->build_tx(1);
$section = $tx['TX_Port1'];
if (($section['PTT_TYPE'] ?? '') !== 'NONE' || isset($section['PTT_GPIOD_LINE']) || isset($section['PTT_PIN']) || isset($section['PTT_SERIAL']) || isset($section['PTT_PORT'])) {
	fail('degraded PTT was not NONE: ' . json_encode($section));
}
$rx = $svx->build_rx(1);
if (($rx['RX_Port1']['SQL_DET'] ?? '') !== 'GPIOD' || ($rx['RX_Port1']['SQL_GPIOD_LINE'] ?? '') !== '26' || ($rx['RX_Port1']['DEEMPHASIS'] ?? '') !== '1') {
	fail('BCM COS was not kept: ' . json_encode($rx['RX_Port1']));
}
if (($rx['RX_Port1']['DTMF_DEC_TYPE'] ?? '') !== 'INTERNAL' || isset($rx['RX_Port1']['SEL5_DEC_TYPE']) || isset($rx['RX_Port1']['1750_MUTING'])) {
	fail('present capture changed the DTMF decoder: ' . json_encode($rx['RX_Port1']));
}
$cosPorts = $ports;
$cosPorts[1]['rxGPIO'] = '498';
$cosPorts[1]['txGPIO'] = '18';
$cosRows = GpioMap::degradedFunctions($cosPorts, array());
$cosNames = array();
foreach ($cosRows as $row) {
	$cosNames[] = $row['function'] . ' ' . $row['pin'];
}
if ($cosNames !== array('COS 498')) {
	fail('degraded COS functions were ' . implode(',', $cosNames));
}
$cosRx = (new SVXLink($settings, $cosPorts, array()))->build_rx(1);
$cosSection = $cosRx['RX_Port1'];
if (($cosSection['SQL_DET'] ?? '') !== 'VOX' || ($cosSection['VOX_THRESH'] ?? '') !== '32767' || ($cosSection['DEEMPHASIS'] ?? '') !== '0' || isset($cosSection['SQL_GPIOD_LINE'])) {
	fail('degraded COS was not a held-closed VOX: ' . json_encode($cosSection));
}
$emptyPorts = $ports;
$emptyPorts[1]['rxGPIO'] = '';
$emptyPorts[1]['txGPIO'] = '';
$emptyRx = (new SVXLink($settings, $emptyPorts, array()))->build_rx(1);
$emptySection = $emptyRx['RX_Port1'];
if (($emptySection['SQL_DET'] ?? '') !== 'VOX' || ($emptySection['VOX_THRESH'] ?? '') !== '32767' || ($emptySection['DEEMPHASIS'] ?? '') !== '0' || ($emptySection['VOX_FILTER_DEPTH'] ?? '') !== '150') {
	fail('empty rxGPIO was not a held-closed VOX: ' . json_encode($emptySection));
}
if (($emptySection['SQL_DET'] ?? '') === 'NONE' || ($emptySection['AUDIO_DEV'] ?? '') !== 'alsa:plughw:0') {
	fail('empty rxGPIO published SQL_DET=NONE or replaced a present capture device');
}
if (!GpioMap::cosHeldClosed($emptyPorts[1], '')) {
	fail('empty COS was not marked held closed');
}
$unresolvedPorts = $emptyPorts;
$unresolvedPorts[1]['rxGPIO'] = '999';
$unresolvedRx = (new SVXLink($settings, $unresolvedPorts, array()))->build_rx(1);
$unresolvedSection = $unresolvedRx['RX_Port1'];
if (($unresolvedSection['SQL_DET'] ?? '') !== 'VOX' || ($unresolvedSection['VOX_THRESH'] ?? '') !== '32767' || ($unresolvedSection['DEEMPHASIS'] ?? '') !== '0' || ($unresolvedSection['SQL_DET'] ?? '') === 'NONE') {
	fail('unresolved rxGPIO was not a held-closed VOX: ' . json_encode($unresolvedSection));
}
$spacePorts = $emptyPorts;
$spacePorts[1]['rxGPIO'] = " \t";
$spaceRx = (new SVXLink($settings, $spacePorts, array()))->build_rx(1);
if (($spaceRx['RX_Port1']['SQL_DET'] ?? '') !== 'VOX' || ($spaceRx['RX_Port1']['SQL_DET'] ?? '') === 'NONE' || ($spaceRx['RX_Port1']['VOX_THRESH'] ?? '') !== '32767') {
	fail('whitespace rxGPIO was not a held-closed VOX: ' . json_encode($spaceRx['RX_Port1']));
}
if (GpioMap::publishSummary('', 'high') !== 'squelch held closed' || GpioMap::publishSummary('   ', 'high') !== 'squelch held closed') {
	fail('empty COS summary did not say squelch held closed');
}
$toneSettings = $settings;
$toneSettings['rxTone'] = '100.0';
$toneSettings['rxCtcssOpenThresh'] = '10';
$toneSettings['rxCtcssCloseThresh'] = '5';
$toneRx = (new SVXLink($toneSettings, $emptyPorts, array()))->build_rx(1);
if (($toneRx['RX_Port1']['SQL_DET'] ?? '') !== 'CTCSS' || ($toneRx['RX_Port1']['DEEMPHASIS'] ?? '') !== '1' || ($toneRx['RX_Port1']['AUDIO_DEV'] ?? '') !== 'alsa:plughw:0') {
	fail('CTCSS-only publish changed: ' . json_encode($toneRx['RX_Port1']));
}
if (GpioMap::cosHeldClosed($emptyPorts[1], '100.0')) {
	fail('CTCSS-only was marked held closed');
}
$sqlite = new SQLite3($db);
$after = $sqlite->querySingle("SELECT rxGPIO || ',' || txGPIO || ',' || portLabel FROM ports WHERE portNum=1");
$sqlite->close();
if ($before !== $after) {
	fail('the stored mapping changed');
}

putenv('ORP_GPIO_SYSFS=' . $with);
$present = GpioMap::degradedFunctions($ports, array());
if ($present !== array()) {
	fail('a present expander was still degraded');
}
$full = new SVXLink($settings, $ports, array());
$fullTx = $full->build_tx(1);
if (($fullTx['TX_Port1']['PTT_TYPE'] ?? '') !== 'GPIOD' || ($fullTx['TX_Port1']['PTT_GPIOD_LINE'] ?? '') !== '2' || ($fullTx['TX_Port1']['PTT_GPIOD_CHIP'] ?? '') !== '/dev/gpiochip2') {
	fail('present expander did not publish the MCP line: ' . json_encode($fullTx['TX_Port1']));
}

$note = $tmp . '/gpio-degraded-note';
file_put_contents($note, GpioMap::degradedStateBody($rows));
putenv('ORP_GPIO_DEGRADED=' . $note);
$html = GpioMap::degradedBannerHtml();
if (strpos($html, 'Pi-Repeater board (MCP23017) not found: PTT, GPIO disabled. Reattach the board and rebuild.') === false
	|| strpos($html, 'svxlink cannot transmit.') === false) {
	fail('banner was ' . $html);
}
file_put_contents($note, "COS 498\n");
$cosHtml = GpioMap::degradedBannerHtml();
if (strpos($cosHtml, 'squelch held closed') === false) {
	fail('COS banner was ' . $cosHtml);
}
$heldBody = GpioMap::degradedStateBody(array(array('function' => 'COS', 'pin' => 'held')));
if ($heldBody !== "COS held\n") {
	fail('empty COS state was ' . json_encode($heldBody));
}
file_put_contents($note, $heldBody);
$heldHtml = GpioMap::degradedBannerHtml();
if (strpos($heldHtml, 'squelch held closed') === false) {
	fail('empty COS banner was ' . $heldHtml);
}
putenv('ORP_PROC_ASOUND=' . $playbackOnly);
$missingRxPorts = $ports;
$missingRxPorts[1]['rxGPIO'] = '26';
$missingRxPorts[1]['txGPIO'] = '18';
$missingTone = $toneSettings;
$missingRx = (new SVXLink($missingTone, $missingRxPorts, array()))->build_rx(1);
$missingSection = $missingRx['RX_Port1'];
$rxStandIn = $missingSection['AUDIO_DEV'] ?? '';
$rxPort = standin_port($rxStandIn, 47900);
if ($rxPort === null || strpos((string) $rxStandIn, 'alsa') !== false) {
	fail('missing capture did not publish UDP: ' . json_encode($missingSection));
}
if (($missingSection['SQL_DET'] ?? '') !== 'VOX' || ($missingSection['VOX_THRESH'] ?? '') !== '32767' || ($missingSection['DEEMPHASIS'] ?? '') !== '0' || ($missingSection['VOX_FILTER_DEPTH'] ?? '') !== '150' || ($missingSection['SQL_DET'] ?? '') === 'NONE' || ($missingSection['SQL_DET'] ?? '') === 'CTCSS') {
	fail('missing capture was not a held-closed VOX: ' . json_encode($missingSection));
}
if (($missingSection['DTMF_DEC_TYPE'] ?? '') !== 'NONE' || ($missingSection['SEL5_DEC_TYPE'] ?? '') !== 'NONE' || ($missingSection['1750_MUTING'] ?? '') !== '0' || ($missingSection['IB_AFSK_ENABLE'] ?? '') !== '0' || ($missingSection['OB_AFSK_ENABLE'] ?? '') !== '0' || isset($missingSection['CTCSS_FQ']) || isset($missingSection['DTMF_SERIAL'])) {
	fail('missing capture left an in-band decoder on: ' . json_encode($missingSection));
}
$logicSettings = $missingTone;
$logicSettings['repeaterDTMF_disable'] = 'False';
$logicSettings['callSign'] = 'W1AW';
$logicSettings['txTone'] = '';
$published = new SVXLink($logicSettings, $missingRxPorts, array());
$iniParts = $published->build_rx(1);
$iniParts += $published->build_logic_repeater('ORP_RepeaterLogic_Port1', 1);
$iniParts['ORP_RepeaterLogic_Port1']['OPEN_ON_1750'] = '500';
$iniParts['ORP_RepeaterLogic_Port1']['OPEN_ON_SEL5'] = '12345';
$iniParts['ORP_RepeaterLogic_Port1']['OPEN_ON_CTCSS'] = '100';
$iniParts['ORP_RepeaterLogic_Port1']['OPEN_ON_DTMF'] = '*';
$iniParts['ORP_RepeaterLogic_Port1']['CLOSE_ON_SEL5'] = '12345';
$iniParts['ORP_RepeaterLogic_Port1']['SEL5_MACRO_RANGE'] = '00000';
$iniParts['ORP_RepeaterLogic_Port1']['CTCSS_TO_TG'] = '1';
$iniParts['RX_Port1']['DTMF_DEC_TYPE'] = 'INTERNAL';
$iniParts['RX_Port1']['DTMF_SERIAL'] = '/dev/ttyS0';
$iniParts['RX_Port1']['SEL5_DEC_TYPE'] = 'INTERNAL';
$iniParts['RX_Port1']['1750_MUTING'] = '1';
$iniParts['RX_Port1']['IB_AFSK_ENABLE'] = '1';
$iniParts['RX_Port1']['OB_AFSK_ENABLE'] = '1';
$iniParts['RX_Port1']['SQL_DET'] = 'CTCSS';
$iniParts = $published->sealPublishedConfig($iniParts);
$ini = $published->build_ini($iniParts);
$rxText = ini_section($ini, 'RX_Port1');
$repeaterText = ini_section($ini, 'ORP_RepeaterLogic_Port1');
if (strpos($rxText, 'DTMF_DEC_TYPE=NONE') === false || strpos($rxText, 'SQL_DET=VOX') === false || strpos($rxText, 'VOX_THRESH=32767') === false || strpos($rxText, 'SEL5_DEC_TYPE=NONE') === false || strpos($rxText, '1750_MUTING=0') === false || strpos($rxText, 'IB_AFSK_ENABLE=0') === false || strpos($rxText, 'OB_AFSK_ENABLE=0') === false) {
	fail('the RX section was not stripped to a held-closed receiver: ' . $rxText);
}
if (strpos($rxText, 'DTMF_SERIAL') !== false) {
	fail('the RX section still contains DTMF_SERIAL');
}
foreach (array('OPEN_ON_1750', 'OPEN_ON_SEL5', 'OPEN_ON_CTCSS', 'OPEN_ON_DTMF', 'CLOSE_ON_SEL5', 'SEL5_MACRO_RANGE', 'CTCSS_TO_TG') as $banned) {
	if (strpos($repeaterText, $banned) !== false) {
		fail('repeater publish still contains ' . $banned);
	}
}
if (strpos($repeaterText, 'OPEN_ON_SQL=1') === false) {
	fail('repeater publish dropped squelch-follow OPEN_ON_SQL');
}
$simplex = new SVXLink($logicSettings, $missingRxPorts, array());
$simplexParts = $simplex->build_rx(1);
$simplexParts += $simplex->build_logic_simplex('ORP_SimplexLogic_Port1', 1, false);
$simplexParts['ORP_SimplexLogic_Port1']['OPEN_ON_1750'] = '500';
$simplexParts['ORP_SimplexLogic_Port1']['OPEN_ON_SEL5'] = '12345';
$simplexParts['ORP_SimplexLogic_Port1']['OPEN_ON_CTCSS'] = '100';
$simplexParts['ORP_SimplexLogic_Port1']['OPEN_ON_DTMF'] = '*';
$simplexParts['ORP_SimplexLogic_Port1']['CLOSE_ON_SEL5'] = '12345';
$simplexParts['ORP_SimplexLogic_Port1']['SEL5_MACRO_RANGE'] = '00000';
$simplexParts['ORP_SimplexLogic_Port1']['CTCSS_TO_TG'] = '1';
$simplexParts['RX_Port1']['DTMF_DEC_TYPE'] = 'INTERNAL';
$simplexParts['RX_Port1']['DTMF_SERIAL'] = '/dev/ttyS0';
$simplexParts['RX_Port1']['1750_MUTING'] = '1';
$simplexParts['RX_Port1']['IB_AFSK_ENABLE'] = '1';
$simplexParts['RX_Port1']['OB_AFSK_ENABLE'] = '1';
$simplexParts = $simplex->sealPublishedConfig($simplexParts);
$simplexIni = $simplex->build_ini($simplexParts);
$simplexRx = ini_section($simplexIni, 'RX_Port1');
$simplexLogic = ini_section($simplexIni, 'ORP_SimplexLogic_Port1');
if (strpos($simplexRx, 'DTMF_DEC_TYPE=NONE') === false || strpos($simplexRx, 'DTMF_SERIAL') !== false || strpos($simplexRx, 'SQL_DET=VOX') === false || strpos($simplexRx, '1750_MUTING=0') === false || strpos($simplexRx, 'IB_AFSK_ENABLE=0') === false || strpos($simplexRx, 'OB_AFSK_ENABLE=0') === false) {
	fail('simplex publish left the RX section unsealed: ' . $simplexRx);
}
foreach (array('OPEN_ON_1750', 'OPEN_ON_SEL5', 'OPEN_ON_CTCSS', 'OPEN_ON_DTMF', 'CLOSE_ON_SEL5', 'SEL5_MACRO_RANGE', 'CTCSS_TO_TG') as $banned) {
	if (strpos($simplexLogic, $banned) !== false) {
		fail('simplex publish still contains ' . $banned);
	}
}
$errno = 0;
$errstr = '';
$heldPort = @stream_socket_server('udp://127.0.0.1:' . $rxPort, $errno, $errstr, STREAM_SERVER_BIND);
if ($heldPort === false) {
	fail('could not hold udp ' . $rxPort . ': ' . $errstr);
}
$busy = new SVXLink($missingTone, $missingRxPorts, array());
$busySection = $busy->build_rx(1)['RX_Port1'];
fclose($heldPort);
$busyDev = isset($busySection['AUDIO_DEV']) ? $busySection['AUDIO_DEV'] : '';
if ($busyDev === $rxStandIn || standin_port($busyDev, 47900) === null || ($busySection['DTMF_DEC_TYPE'] ?? '') !== 'NONE') {
	fail('a busy stand-in port was reused: ' . json_encode($busySection));
}
if (strpos(AudioMap::stateBody($busy->audioDegradedRows()), $busyDev) === false) {
	fail('the state file omitted the stand-in port ' . $busyDev);
}
$rxBuilder = new SVXLink($missingTone, $missingRxPorts, array());
$rxBuilder->build_rx(1);
$missingRows = $rxBuilder->audioDegradedRows();
if ($missingRows === array() || ($missingRows[0]['direction'] ?? '') !== 'RX' || ($missingRows[0]['device'] ?? '') !== 'alsa:plughw:0') {
	fail('missing capture was not recorded: ' . json_encode($missingRows));
}
putenv('ORP_PROC_ASOUND=' . $captureOnly);
$txBuilder = new SVXLink($settings, $ports, array());
$missingTx = $txBuilder->build_tx(1);
$txSection = $missingTx['TX_Port1'];
$txStandIn = $txSection['AUDIO_DEV'] ?? '';
if (standin_port($txStandIn, 47800) === null || ($txSection['PTT_TYPE'] ?? '') !== 'NONE') {
	fail('missing playback did not publish a UDP sink and PTT NONE: ' . json_encode($txSection));
}
foreach (array('PTT_PIN', 'PTT_PORT', 'PTT_SERIAL', 'PTT_GPIOD_LINE', 'PTT_GPIOD_CHIP', 'PTT_GPIO') as $key) {
	if (isset($txSection[$key])) {
		fail('missing playback added ' . $key);
	}
}
$txRows = $txBuilder->audioDegradedRows();
if (($txRows[0]['direction'] ?? '') !== 'TX' || ($txRows[0]['device'] ?? '') !== 'alsa:plughw:0') {
	fail('missing playback was not recorded: ' . json_encode($txRows));
}
putenv('ORP_PROC_ASOUND=' . $noCard);
$both = new SVXLink($settings, $ports, array());
$bothRx = $both->build_rx(1);
$bothTx = $both->build_tx(1);
if (standin_port($bothRx['RX_Port1']['AUDIO_DEV'] ?? '', 47900) === null || ($bothRx['RX_Port1']['SQL_DET'] ?? '') !== 'VOX' || ($bothTx['TX_Port1']['PTT_TYPE'] ?? '') !== 'NONE' || standin_port($bothTx['TX_Port1']['AUDIO_DEV'] ?? '', 47800) === null) {
	fail('a missing card did not degrade both directions: ' . json_encode(array($bothRx['RX_Port1']['AUDIO_DEV'] ?? '', $bothTx['TX_Port1']['AUDIO_DEV'] ?? '')));
}
$nameCard = $tmp . '/asound-name-' . getmypid();
plant_asound($nameCard, "00-00: USB Capture : USB Capture : playback 1\n");
putenv('ORP_PROC_ASOUND=' . $nameCard);
if (AudioMap::hasEndpoint('alsa:plughw:0', 'capture') || !AudioMap::hasEndpoint('alsa:plughw:0', 'playback')) {
	fail('a PCM name containing Capture was treated as a capture stream');
}
if (!mkdir($nameCard . '/card0/pcm0c', 0755, true) && !is_dir($nameCard . '/card0/pcm0c')) {
	fail('pcm0c');
}
if (!AudioMap::hasEndpoint('alsa:plughw:0', 'capture')) {
	fail('pcm0c was not treated as a capture stream');
}
$audioNote = $tmp . '/audio-degraded-note';
$audioRows = array(
	array('direction' => 'RX', 'device' => 'alsa:plughw:0', 'fallback' => 'udp:127.0.0.1:47901'),
	array('direction' => 'TX', 'device' => 'alsa:plughw:1', 'fallback' => 'udp:127.0.0.1:47801'),
);
$audioBody = AudioMap::stateBody($audioRows);
if ($audioBody !== "RX alsa:plughw:0 udp:127.0.0.1:47901\nTX alsa:plughw:1 udp:127.0.0.1:47801\n") {
	fail('audio state omitted the stand-in port: ' . json_encode($audioBody));
}
file_put_contents($audioNote, $audioBody);
putenv('ORP_AUDIO_DEGRADED=' . $audioNote);
$audioHtml = AudioMap::degradedBannerHtml();
if (strpos($audioHtml, 'Audio capture device alsa:plughw:0 not found: receiver audio disabled, squelch held closed. Stand-in udp:127.0.0.1:47901. Attach the sound card and rebuild.') === false) {
	fail('capture banner was ' . $audioHtml);
}
if (strpos($audioHtml, 'Audio playback device alsa:plughw:1 not found: transmitter audio disabled. Stand-in udp:127.0.0.1:47801. Attach the sound card and rebuild.') === false) {
	fail('playback banner was ' . $audioHtml);
}
$flash = GpioMap::rebuildQuery(array(), $audioRows);
if ($flash !== 'audio_degraded=1' || strpos($flash, 'publish_failed') !== false || strpos($flash, 'gpio_expander_missing') !== false || strpos($flash, 'gpio_setup_failed') !== false) {
	fail('audio flash query was ' . $flash);
}
$update = file_get_contents($root . '/functions/svxlink_update.php');
$header = file_get_contents($root . '/includes/header.php');
if (!is_string($update) || strpos($update, 'GpioMap::rebuildQuery') === false || !is_string($header) || strpos($header, 'audio_degraded') === false) {
	fail('the rebuild redirect does not set audio_degraded');
}
putenv('ORP_PROC_ASOUND=' . $duplex);
echo "ok: a missing MCP23017 publishes PTT as NONE, keeps the database, and shows the banner\n";
echo "ok: a present MCP23017 publishes the stored expander line\n";
echo "ok: a missing capture publishes held-closed UDP and a missing playback publishes PTT NONE\n";
