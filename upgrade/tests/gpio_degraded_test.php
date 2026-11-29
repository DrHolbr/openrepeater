<?php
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
if (($emptySection['SQL_DET'] ?? '') === 'NONE') {
	fail('empty rxGPIO published SQL_DET=NONE');
}
$toneSettings = $settings;
$toneSettings['rxTone'] = '100.0';
$toneSettings['rxCtcssOpenThresh'] = '10';
$toneSettings['rxCtcssCloseThresh'] = '5';
$toneRx = (new SVXLink($toneSettings, $emptyPorts, array()))->build_rx(1);
if (($toneRx['RX_Port1']['SQL_DET'] ?? '') !== 'CTCSS' || ($toneRx['RX_Port1']['SQL_DET'] ?? '') === 'VOX') {
	fail('CTCSS-only publish changed: ' . json_encode($toneRx['RX_Port1']));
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
echo "ok: a missing MCP23017 publishes PTT as NONE, keeps the database, and shows the banner\n";
echo "ok: a present MCP23017 publishes the stored expander line\n";
