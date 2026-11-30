<?php
require_once __DIR__ . '/lib/refuse_root.php';
// BCM n is a GPIOD line n and, when the SoC chip publishes its base, sysfs base+n.
// 496-511 stays an MCP23017 offset. The firmware expander is not that chip.
$root = dirname(__DIR__, 2);
require $root . '/includes/classes/GpioMap.php';
require $root . '/includes/classes/SVXLink_GPIO.php';

function fail($msg) {
	fwrite(STDERR, "FAIL: {$msg}\n");
	exit(1);
}

$sys = getenv('ORP_GPIO_SYSFS');
if (!is_string($sys) || $sys === '') {
	fail('ORP_GPIO_SYSFS is unset');
}
putenv('ORP_GPIO_SYSFS=' . $sys);

$low = GpioMap::resolvePublish('26', 'low');
if ($low['kind'] !== 'gpiod' || $low['line'] !== '!26' || $low['chip'] !== '/dev/gpiochip0' || $low['sysfs'] !== 538) {
	fail('BCM 26 was not sysfs 538 and GPIOD line !26');
}
$high = GpioMap::resolvePublish('18', 'high');
if ($high['sysfs'] !== 530 || $high['line'] !== '18') {
	fail('BCM 18 was not sysfs 530');
}
$missing = GpioMap::resolvePublish('498', 'high');
if ($missing['kind'] !== 'absent_expander' || $missing['expander'] !== 'MCP23017' || $missing['offset'] !== 2) {
	fail('498 was not reported as a missing MCP23017');
}
$dtmf = GpioMap::resolvePublish('1234', 'high');
if ($dtmf['kind'] !== 'unresolved') {
	fail('DTMF code 1234 was treated as a GPIO');
}

$with = $sys . '-mcp';
if (!is_dir($with . '/gpiochip600')) {
	fail('mcp fixture is missing');
}
putenv('ORP_GPIO_SYSFS=' . $with);
$present = GpioMap::resolvePublish('498', 'high');
if ($present['kind'] !== 'gpiod' || $present['chip'] !== '/dev/gpiochip2' || $present['line'] !== '2' || $present['sysfs'] !== 602) {
	fail('498 was not the live MCP23017 base plus offset 2');
}
$still = GpioMap::resolvePublish('26', 'low');
if ($still['sysfs'] !== 538 || $still['chip'] !== '/dev/gpiochip0') {
	fail('the firmware expander was used as the SoC chip');
}

putenv('ORP_GPIO_SYSFS=' . $sys);
$gpio = new SVXLink_GPIO(array(
	array('gpio_num' => '26', 'direction' => 'in', 'active' => 'low'),
	array('gpio_num' => '18', 'direction' => 'out', 'active' => 'high'),
	array('gpio_num' => '498', 'direction' => 'out', 'active' => 'high'),
	array('gpio_num' => '20', 'direction' => 'out', 'active' => 'high'),
));
$text = $gpio->build_gpio_config();
foreach (array('gpio538', 'gpio530', 'gpio532') as $id) {
	if (strpos($text, $id) === false) {
		fail("gpio.conf did not translate to {$id}");
	}
}
if (strpos($text, 'gpio26') !== false || strpos($text, 'gpio498') !== false || strpos($text, 'gpio18') !== false || strpos($text, 'gpio20') !== false) {
	fail('gpio.conf still names a raw BCM or legacy MCP id');
}
echo "ok: BCM pins use base 512 and an absent MCP23017 is not exported\n";
echo "ok: a present MCP23017 uses its own base, not 496\n";
