<?php
require_once __DIR__ . '/lib/refuse_root.php';
// www-data writes the rebuild into the staged directory. It does not open
// /etc/svxlink. Root installs that tree with orp_helper config publish.
$root = $argv[1];
$_SERVER['DOCUMENT_ROOT'] = $root;
require $root . '/includes/classes/PathGuard.php';
require $root . '/includes/classes/SVXLink.php';
require $root . '/includes/classes/SVXLink_GPIO.php';

function fail($msg) {
	fwrite(STDERR, "FAIL: {$msg}\n");
	exit(1);
}

$www = posix_getpwnam('www-data');
if (!is_array($www) || posix_geteuid() !== (int)$www['uid']) {
	fail('writer uid is not www-data');
}
$staged = '/var/lib/openrepeater/staged';
$info = stat($staged);
if ($info === false || ($info['mode'] & 07777) !== 01770 || (int)$info['uid'] !== 0 || (int)$info['gid'] !== (int)$www['gid']) {
	fail('staged dir is not root:www-data mode 1770');
}
if (getenv('ORP_BENCH_TEST_HARNESS') === '1' || getenv('ORP_ROOT')) {
	fail('this writer uses the production destination, not a test-user fixture');
}

$settings = array(
	'callSign' => 'W1AW',
	'txTailValueSec' => '1',
	'txTone' => '',
	'txCtcssLevel' => '',
	'rxTone' => '',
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
$svx = new SVXLink($settings, $ports, array());
$config = array('GLOBAL' => array());
$config += $svx->build_rx(1);
$config += $svx->build_tx(1);
$config += $svx->build_logic_repeater('ORP_RepeaterLogic_Port1', 1);
$config['GLOBAL'] += $svx->build_global();
if (($config['TX_Port1']['PTT_TYPE'] ?? '') !== 'GPIOD' || ($config['TX_Port1']['PTT_GPIOD_LINE'] ?? '') !== '18' || ($config['TX_Port1']['PTT_GPIOD_CHIP'] ?? '') !== '/dev/gpiochip0') {
	fail('stored transmitter pin was not a GPIOD line');
}
if (($config['RX_Port1']['SQL_DET'] ?? '') !== 'GPIOD' || ($config['RX_Port1']['SQL_GPIOD_LINE'] ?? '') !== '17') {
	fail('stored squelch pin was not a GPIOD line');
}
$gpioBuilder = new SVXLink_GPIO(array(
	array('gpio_num' => '18', 'direction' => 'out', 'active' => 'high'),
));
$gpioTextIn = $gpioBuilder->build_gpio_config();
$conf = $staged . '/svxlink.conf';
$gpio = $staged . '/gpio.conf';
if ($svx->write_config($config, 'svxlink.conf', 'ini') !== true) {
	fail('svxlink.conf was not written');
}
if ($svx->write_config($gpioTextIn, 'gpio.conf', 'text') !== true) {
	fail('gpio.conf was not written');
}
$confOwner = stat($conf);
$gpioOwner = stat($gpio);
if ($confOwner === false || $gpioOwner === false
	|| (int)$confOwner['uid'] !== (int)$www['uid'] || (int)$gpioOwner['uid'] !== (int)$www['uid']) {
	fail('staged files are not owned by www-data');
}
$confText = file_get_contents($conf);
$gpioText = file_get_contents($gpio);
if ($confText === false || $gpioText === false || $confText === $gpioText) {
	fail('svxlink.conf and gpio.conf were not separate files');
}
foreach (array(
	'[GLOBAL]',
	'LOGICS=ORP_RepeaterLogic_Port1',
	'[ORP_RepeaterLogic_Port1]',
	'TYPE=Repeater',
	'RX=RX_Port1',
	'TX=TX_Port1',
	'[RX_Port1]',
	'[TX_Port1]',
	'PTT_TYPE=GPIOD',
	'PTT_GPIOD_CHIP=/dev/gpiochip0',
	'PTT_GPIOD_LINE=18',
) as $needle) {
	if (strpos($confText, $needle) === false) {
		fail('svxlink.conf is missing ' . $needle);
	}
}
foreach (array('GPIO_OUT_HIGH', 'GPIO_OUT_LOW', 'GPIO_IN_HIGH', 'GPIO_IN_LOW', 'GPIO_PATH') as $gpioKey) {
	if (strpos($confText, $gpioKey) !== false) {
		fail('gpio.conf content was written into svxlink.conf');
	}
}
if (strpos($gpioText, 'GPIO_OUT_HIGH="gpio530"') === false) {
	fail('gpio.conf did not translate BCM 18 to sysfs 530');
}
if (strpos($gpioText, 'gpio18') !== false) {
	fail('gpio.conf still names BCM 18 as a sysfs id');
}
echo "ok: www-data staged svxlink.conf and gpio.conf as separate files\n";
