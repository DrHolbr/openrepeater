<?php
#####################################################################################################
# Read-only GPIO name map
#
# Logical names and stored numbers come from includes/board_definitions.php.
# BCM 0-27 is translated to the Raspberry Pi 40-pin header only as a candidate.
# Numbers outside that range stay unresolved. Nothing in this class drives a pin.
#####################################################################################################

class GpioMap {

	public static function headerMap() {
		// Physical header pin for each BCM offset on the 40-pin Raspberry Pi header.
		return array(
			0 => 27, 1 => 28, 2 => 3, 3 => 5, 4 => 7, 5 => 29, 6 => 31, 7 => 26,
			8 => 24, 9 => 21, 10 => 19, 11 => 23, 12 => 32, 13 => 33, 14 => 8, 15 => 10,
			16 => 36, 17 => 11, 18 => 12, 19 => 35, 20 => 38, 21 => 40, 22 => 15, 23 => 16,
			24 => 18, 25 => 22, 26 => 37, 27 => 13,
		);
	}

	public static function classifyNumber($number) {
		$digits = (string) $number;
		$empty = array(
			'class' => 'unresolved',
			'bcm' => null,
			'physical_pin' => null,
			'chip_candidate' => null,
			'line_offset_candidate' => null,
			'expander_pin' => null,
			'support_state' => 'unresolved-evidence-gap',
			'activation' => 'not-applied',
			'evidence' => 'The stored value is not a decimal GPIO number. No line is requested.',
		);
		if ($digits === '' || !ctype_digit($digits)) {
			return $empty;
		}
		$n = (int) $digits;
		$map = self::headerMap();
		if ($n >= 0 && $n <= 27 && array_key_exists($n, $map)) {
			return array(
				'class' => 'bcm_header_candidate',
				'bcm' => $n,
				'physical_pin' => $map[$n],
				// gpiochip0 on the Pi 3B+ SoC is pinctrl-bcm2835. The line
				// offset equals the BCM number. This is not a reading from
				// the running Pi and it is not a command to drive the line.
				'chip_candidate' => 'gpiochip0',
				'line_offset_candidate' => $n,
				'expander_pin' => null,
				'support_state' => 'header-candidate-not-driven',
				'activation' => 'not-applied',
				'evidence' => 'BCM ' . $n . ' is header pin ' . $map[$n] . ' and gpiochip0 line ' . $n . '. Not driven.',
			);
		}
		if ($n >= 496 && $n <= 511) {
			$offset = $n - 496;
			$pin = null;
			if ($offset <= 7) {
				$pin = 'GPA' . $offset;
			}
			$evidence = 'If the old kernel gpio base was 496, this is MCP23017 line offset ' . $offset . '.';
			if ($pin !== null) {
				$evidence .= ' The ICS manual names ' . $n . ' as ' . $pin . '.';
			} else {
				$evidence .= ' The ICS manual does not name the MCP23017 pin for ' . $n . '.';
			}
			$evidence .= ' It is not a BCM number. orp-test has no MCP23017, so the line is not present. Activation is not applied.';
			return array(
				'class' => 'conditional_mcp23017_offset',
				'bcm' => null,
				'physical_pin' => null,
				'chip_candidate' => 'mcp23017-if-base-496',
				'line_offset_candidate' => $offset,
				'expander_pin' => $pin,
				'support_state' => 'conditional-expander-chip-absent',
				'activation' => 'not-applied',
				'evidence' => $evidence,
			);
		}
		return array(
			'class' => 'unresolved_evidence_gap',
			'bcm' => null,
			'physical_pin' => null,
			'chip_candidate' => null,
			'line_offset_candidate' => null,
			'expander_pin' => null,
			'support_state' => 'unresolved-evidence-gap',
			'activation' => 'not-applied',
			'evidence' => 'No board document in this tree assigns ' . $n . ' to a BCM line or a conditional expander offset. Activation is not applied.',
		);
	}

	public static function loadDefinitions($path) {
		$board_definitions = array();
		include $path;
		return $board_definitions;
	}

	private static function row($source, $manufacturer, $model, $version, $port, $logical, $number, $direction, $active, $note) {
		$class = self::classifyNumber($number);
		return array(
			'source' => $source,
			'manufacturer' => $manufacturer,
			'model' => $model,
			'version' => $version,
			'port' => $port,
			'logical_name' => $logical,
			'stored_number' => (string) $number,
			'direction' => $direction,
			'preset_active' => $active,
			'class' => $class['class'],
			'bcm' => $class['bcm'],
			'physical_pin' => $class['physical_pin'],
			'libgpiod_chip' => null,
			'libgpiod_offset' => null,
			'chip_candidate' => $class['chip_candidate'],
			'line_offset_candidate' => $class['line_offset_candidate'],
			'expander_pin' => $class['expander_pin'],
			'support_state' => $class['support_state'],
			'activation' => 'not-applied',
			'output_supported' => false,
			'drivable' => false,
			'note' => $note . ' ' . $class['evidence'],
		);
	}

	public static function typedConfigLine($row) {
		$number = (string) $row['stored_number'];
		if ($row['class'] === 'bcm_header_candidate') {
			return '# not-applied gpiochip0 line ' . $row['line_offset_candidate']
				. ' direction ' . $row['direction']
				. ' active ' . $row['preset_active'];
		}
		if ($row['class'] === 'conditional_mcp23017_offset') {
			return '# not-applied stored ' . $number
				. ' conditional MCP23017 offset ' . $row['line_offset_candidate']
				. ' if base 496; chip absent; not a BCM number';
		}
		return '# not-applied stored ' . $number . ' unresolved; activation not applied';
	}

	public static function fromDefinitions($definitions) {
		$rows = array();
		foreach ($definitions as $board) {
			$note = 'ORP preset value. Header pin is a BCM candidate only. Not evidence of attached wiring. Not configured as a libgpiod line.';
			if (!empty($board['ports'])) {
				foreach ($board['ports'] as $portNum => $port) {
					if (isset($port['rxGPIO']) && $port['rxGPIO'] !== '') {
						$rows[] = self::row(
							'orp_preset',
							$board['manufacturer'],
							$board['model'],
							$board['version'],
							$portNum,
							'rxGPIO',
							$port['rxGPIO'],
							'in',
							isset($port['rxGPIO_active']) ? $port['rxGPIO_active'] : '',
							$note
						);
					}
					if (isset($port['txGPIO']) && $port['txGPIO'] !== '') {
						$rows[] = self::row(
							'orp_preset',
							$board['manufacturer'],
							$board['model'],
							$board['version'],
							$portNum,
							'txGPIO',
							$port['txGPIO'],
							'out',
							isset($port['txGPIO_active']) ? $port['txGPIO_active'] : '',
							$note . ' Output is not driven.'
						);
					}
				}
			}
		}
		return $rows;
	}

	public static function unsupportedComments() {
		// Mirrors the "Not Yet Supported by ORP" comments in includes/board_definitions.php.
		$items = array(
			array('CTCSS1', 24, 'low'),
			array('CTCSS2', 25, 'low'),
			array('CTCSS_ENC1', 13, 'low'),
			array('CTCSS2_ENC', 27, 'low'),
		);
		$rows = array();
		foreach ($items as $item) {
			$rows[] = self::row(
				'orp_source_comment_unsupported',
				'ICS Controllers',
				'Pi Repeater 2X',
				'comment only',
				null,
				$item[0],
				$item[1],
				'comment',
				$item[2],
				'Present only as a source comment. ORP does not configure this signal. Not evidence of attached wiring.'
			);
		}
		return $rows;
	}

	public static function icsManualBaseline() {
		// ICS PI-REPEATER-2X manual, section "Hardware GPIO Pin number assignments".
		// Pi 3B baseline. The manual says expander numbers move across OS revisions.
		$signals = array(
			array('PTT', 1, 506),
			array('PTT', 2, 507),
			array('COS', 1, 26),
			array('COS', 2, 23),
			array('CTCSS', 1, 24),
			array('CTCSS', 2, 25),
			array('GPA0', null, 496),
			array('GPA1', null, 497),
			array('GPA2', null, 498),
			array('GPA3', null, 499),
			array('GPA4', null, 500),
			array('GPA5', null, 501),
			array('GPA6', null, 502),
			array('GPA7', null, 503),
		);
		$rows = array();
		foreach ($signals as $item) {
			$rows[] = self::row(
				'ics_manual_baseline',
				'ICS Controllers',
				'Pi Repeater 2X',
				'manual HW3.x/HW4.x Pi 3B baseline',
				$item[1],
				$item[0],
				$item[2],
				'manual',
				'',
				'Manual baseline only. Not measured on orp-test. Not programmed.'
			);
		}
		return $rows;
	}

	public static function fromStoredPorts($ports) {
		$rows = array();
		if (!is_array($ports)) {
			return $rows;
		}
		foreach ($ports as $port) {
			$note = 'Row in the tracked OpenRepeater ports table. Not a measurement on this Pi and not a configured libgpiod line.';
			if (isset($port['rxGPIO']) && $port['rxGPIO'] !== '') {
				$rows[] = self::row('openrepeater_db', 'database', 'ports', 'openrepeater.db', $port['portNum'], 'rxGPIO', $port['rxGPIO'], 'in', isset($port['rxGPIO_active']) ? $port['rxGPIO_active'] : '', $note);
			}
			if (isset($port['txGPIO']) && $port['txGPIO'] !== '') {
				$rows[] = self::row('openrepeater_db', 'database', 'ports', 'openrepeater.db', $port['portNum'], 'txGPIO', $port['txGPIO'], 'out', isset($port['txGPIO_active']) ? $port['txGPIO_active'] : '', $note . ' Output is not driven.');
			}
		}
		return $rows;
	}

	public static function fromStoredGpios($gpios) {
		$rows = array();
		if (!is_array($gpios)) {
			return $rows;
		}
		foreach ($gpios as $pin) {
			$rows[] = self::row(
				'openrepeater_db',
				'database',
				'gpio_pins',
				'openrepeater.db',
				null,
				isset($pin['description']) ? $pin['description'] : 'gpio_num',
				$pin['gpio_num'],
				isset($pin['direction']) ? $pin['direction'] : '',
				isset($pin['active']) ? $pin['active'] : '',
				'Row in gpio_pins. Not exported and not driven.'
			);
		}
		return $rows;
	}

	public static function report($definitions) {
		return array_merge(
			self::fromDefinitions($definitions),
			self::unsupportedComments(),
			self::icsManualBaseline()
		);
	}

	public static function allowsRequestMethod($method) {
		return strtoupper((string) $method) === 'GET';
	}

	public static function sysfsRoot() {
		$env = getenv('ORP_GPIO_SYSFS');
		if (is_string($env) && $env !== '' && $env[0] === '/' && strpos($env, "\0") === false && strpos($env, '..') === false) {
			return rtrim($env, '/');
		}
		return '/sys/class/gpio';
	}

	private static function readChipFile($path) {
		if (!is_file($path) || is_link($path)) {
			return '';
		}
		$text = file_get_contents($path);
		if (!is_string($text)) {
			return '';
		}
		$text = trim($text);
		if ($text === '' || strlen($text) > 128 || strpos($text, "\n") !== false || strpos($text, "\0") !== false) {
			return '';
		}
		return $text;
	}

	public static function scanChips($root = null) {
		if (!is_string($root) || $root === '') {
			$root = self::sysfsRoot();
		}
		$chips = array();
		if (!is_dir($root) || is_link($root)) {
			return $chips;
		}
		$dirs = glob($root . '/gpiochip*', GLOB_ONLYDIR);
		if (!is_array($dirs)) {
			return $chips;
		}
		foreach ($dirs as $dir) {
			// gpiochipN is a symlink into the device tree on a real Pi, and an
			// exported gpioN is too. This scan only reads the chip. The
			// directory symlink is followed; a symlink for label, base, or
			// devname itself is still refused by readChipFile.
			if (is_link($dir) && realpath($dir) === false) {
				continue;
			}
			$baseName = basename($dir);
			if (!preg_match('/^gpiochip[0-9]+$/', $baseName)) {
				continue;
			}
			$baseText = self::readChipFile($dir . '/base');
			$devname = self::readChipFile($dir . '/devname');
			if (!preg_match('/^gpiochip[0-9]+$/', $devname)) {
				$devname = '';
			}
			$chips[] = array(
				'label' => self::readChipFile($dir . '/label'),
				'base' => ctype_digit($baseText) ? (int) $baseText : null,
				'devname' => $devname,
			);
		}
		return $chips;
	}

	public static function socChip($chips) {
		foreach ($chips as $chip) {
			if (preg_match('/bcm2835|bcm2711|bcm2712|pinctrl-bcm|pinctrl-rp1/i', $chip['label'])) {
				return $chip;
			}
		}
		return null;
	}

	public static function expanderChip($chips) {
		foreach ($chips as $chip) {
			if (preg_match('/mcp23017/i', $chip['label'])) {
				return $chip;
			}
		}
		return null;
	}

	public static function lineToken($offset, $active) {
		$line = (string) (int) $offset;
		if (strtolower((string) $active) === 'low') {
			return '!' . $line;
		}
		return $line;
	}

	// Stored numbers are BCM 0-27 or the legacy MCP23017 sysfs range 496-511.
	// Trixie 6.x gpiochip0 base is 512, so BCM 26 is sysfs 538 and must not be
	// written as gpio26. SvxLink 26.05 opens the line itself when the type is GPIOD.
	public static function resolvePublish($number, $active = 'high', $chips = null) {
		if (is_string($number)) {
			$number = trim($number);
		}
		if (!is_array($chips)) {
			$chips = self::scanChips();
		}
		$class = self::classifyNumber($number);
		if ($class['class'] === 'bcm_header_candidate') {
			$soc = self::socChip($chips);
			$chipPath = ($soc && $soc['devname'] !== '') ? '/dev/' . $soc['devname'] : '/dev/gpiochip0';
			$base = ($soc && $soc['base'] !== null) ? $soc['base'] : null;
			return array(
				'kind' => 'gpiod',
				'space' => 'bcm',
				'chip' => $chipPath,
				'line' => self::lineToken($class['line_offset_candidate'], $active),
				'offset' => $class['line_offset_candidate'],
				'sysfs' => $base === null ? null : $base + $class['line_offset_candidate'],
				'pin' => (string) (int) $number,
			);
		}
		if ($class['class'] === 'conditional_mcp23017_offset') {
			$expander = self::expanderChip($chips);
			if ($expander === null || $expander['devname'] === '') {
				return array(
					'kind' => 'absent_expander',
					'space' => 'legacy_sysfs_base_496',
					'pin' => (string) (int) $number,
					'expander' => 'MCP23017',
					'offset' => $class['line_offset_candidate'],
					'expander_pin' => $class['expander_pin'],
				);
			}
			$base = $expander['base'];
			return array(
				'kind' => 'gpiod',
				'space' => 'mcp23017',
				'chip' => '/dev/' . $expander['devname'],
				'line' => self::lineToken($class['line_offset_candidate'], $active),
				'offset' => $class['line_offset_candidate'],
				'sysfs' => $base === null ? null : $base + $class['line_offset_candidate'],
				'pin' => (string) (int) $number,
				'expander' => 'MCP23017',
			);
		}
		if ($number === null || $number === '') {
			return array('kind' => 'empty');
		}
		return array(
			'kind' => 'unresolved',
			'space' => 'unknown',
			'pin' => (string) $number,
		);
	}

	public static function degradedStateBody($rows) {
		if (!is_array($rows) || $rows === array()) {
			return '';
		}
		$lines = array();
		foreach ($rows as $row) {
			if (!is_array($row)) {
				continue;
			}
			$fn = isset($row['function']) ? (string) $row['function'] : '';
			$pin = isset($row['pin']) ? (string) $row['pin'] : '';
			if ($fn === 'COS' && $pin === 'held') {
				$lines[] = 'COS held';
				continue;
			}
			if (!preg_match('/^(PTT|COS|GPIO)$/', $fn) || !preg_match('/^[0-9]+$/', $pin)) {
				continue;
			}
			$lines[] = $fn . ' ' . $pin;
		}
		if ($lines === array()) {
			return '';
		}
		return implode("\n", $lines) . "\n";
	}

	public static function degradedStatePath() {
		$override = getenv('ORP_GPIO_DEGRADED');
		if (is_string($override) && $override !== '' && $override[0] === '/' && strpos($override, '..') === false) {
			return $override;
		}
		$root = getenv('ORP_ROOT');
		$rel = '/var/lib/openrepeater/gpio-degraded';
		if (is_string($root) && $root !== '' && $root[0] === '/' && $root !== '/' && strpos($root, '..') === false) {
			return rtrim($root, '/') . $rel;
		}
		return $rel;
	}

	public static function degradedFunctions($ports, $gpios = null, $chips = null) {
		if (!is_array($chips)) {
			$chips = self::scanChips();
		}
		$rows = array();
		$seen = array();
		$add = function ($fn, $pin) use (&$rows, &$seen) {
			$key = $fn . ' ' . $pin;
			if (isset($seen[$key])) {
				return;
			}
			$seen[$key] = true;
			$rows[] = array('function' => $fn, 'pin' => (string) $pin);
		};
		if (is_array($ports)) {
			foreach ($ports as $port) {
				if (!is_array($port)) {
					continue;
				}
				$rxMode = isset($port['rxMode']) ? strtolower((string) $port['rxMode']) : '';
				$tone = isset($port['rxTone']) ? (string) $port['rxTone'] : '';
				if ($rxMode !== '' && $rxMode !== 'vox' && $tone === '' && isset($port['rxGPIO']) && $port['rxGPIO'] !== '') {
					$resolved = self::resolvePublish($port['rxGPIO'], isset($port['rxGPIO_active']) ? $port['rxGPIO_active'] : 'high', $chips);
					if ($resolved['kind'] === 'absent_expander') {
						$add('COS', $resolved['pin']);
					}
				}
				if (isset($port['txGPIO']) && $port['txGPIO'] !== '') {
					$resolved = self::resolvePublish($port['txGPIO'], isset($port['txGPIO_active']) ? $port['txGPIO_active'] : 'high', $chips);
					if ($resolved['kind'] === 'absent_expander') {
						$add('PTT', $resolved['pin']);
					}
				}
			}
		}
		if (is_array($gpios)) {
			foreach ($gpios as $gpio) {
				if (!is_array($gpio) || !isset($gpio['gpio_num']) || $gpio['gpio_num'] === '') {
					continue;
				}
				$resolved = self::resolvePublish($gpio['gpio_num'], isset($gpio['active']) ? $gpio['active'] : 'high', $chips);
				if ($resolved['kind'] === 'absent_expander') {
					$add('GPIO', $resolved['pin']);
				}
			}
		}
		return $rows;
	}

	public static function degradedBannerHtml() {
		$path = self::degradedStatePath();
		if (!is_string($path) || $path === '' || is_link($path) || !is_file($path)) {
			return '';
		}
		$body = file_get_contents($path);
		if (!is_string($body) || $body === '') {
			return '';
		}
		$functions = array();
		$ptt = false;
		$cos = false;
		$held = false;
		foreach (preg_split("/\r\n|\n|\r/", $body) as $line) {
			$line = trim($line);
			if ($line === 'COS held') {
				$held = true;
				$cos = true;
				continue;
			}
			if (preg_match('/^(PTT|COS|GPIO) ([0-9]+)$/', $line, $match) !== 1) {
				continue;
			}
			$functions[$match[1]] = true;
			if ($match[1] === 'PTT') {
				$ptt = true;
			}
			if ($match[1] === 'COS') {
				$cos = true;
			}
		}
		if ($functions === array()) {
			if ($held) {
				return '<div class="alert alert-error">' . htmlspecialchars('Receiver squelch held closed.', ENT_QUOTES, 'UTF-8') . '</div>';
			}
			return '';
		}
		$text = 'Pi-Repeater board (MCP23017) not found: ' . implode(', ', array_keys($functions)) . ' disabled. Reattach the board and rebuild.';
		if ($ptt) {
			$text .= ' svxlink cannot transmit.';
		}
		if ($cos) {
			$text .= ' squelch held closed.';
		}
		return '<div class="alert alert-error">' . htmlspecialchars($text, ENT_QUOTES, 'UTF-8') . '</div>';
	}

	public static function pttSqlBlocker($ports, $chips = null) {
		if (!is_array($ports)) {
			return null;
		}
		if (!is_array($chips)) {
			$chips = self::scanChips();
		}
		foreach ($ports as $port) {
			if (!is_array($port)) {
				continue;
			}
			// An unresolved or blank COS pin is published held closed. It is
			// not a hard failure and it is not SQL_DET=NONE.
			if (isset($port['txGPIO']) && trim((string) $port['txGPIO']) !== '') {
				$resolved = self::resolvePublish($port['txGPIO'], isset($port['txGPIO_active']) ? $port['txGPIO_active'] : 'high', $chips);
				if ($resolved['kind'] === 'unresolved') {
					$resolved['role'] = 'PTT';
					return $resolved;
				}
			}
		}
		return null;
	}

	public static function pttOrSqlUsesGpio($ports) {
		if (!is_array($ports)) {
			return false;
		}
		foreach ($ports as $port) {
			if (!is_array($port)) {
				continue;
			}
			$rxMode = isset($port['rxMode']) ? strtolower((string) $port['rxMode']) : '';
			if ($rxMode !== '' && $rxMode !== 'vox' && isset($port['rxGPIO']) && trim((string) $port['rxGPIO']) !== '') {
				return true;
			}
			if (isset($port['txGPIO']) && trim((string) $port['txGPIO']) !== '') {
				return true;
			}
		}
		return false;
	}

	public static function publishSummary($number, $active = 'high', $chips = null) {
		$resolved = self::resolvePublish($number, $active, $chips);
		if ($resolved['kind'] === 'gpiod') {
			return $resolved['chip'] . ' line ' . $resolved['line'];
		}
		if ($resolved['kind'] === 'absent_expander') {
			return 'MCP23017 absent, pin ' . $resolved['pin'] . ' offset ' . $resolved['offset'];
		}
		if ($resolved['kind'] === 'empty') {
			return 'squelch held closed';
		}
		return 'unresolved ' . $resolved['pin'];
	}

	// Empty, whitespace, or unresolved COS with no CTCSS tone. A tone stays CTCSS.
	public static function cosHeldClosed($port, $settingsTone = '') {
		if (!is_array($port)) {
			return false;
		}
		$rxMode = isset($port['rxMode']) ? strtolower(trim((string) $port['rxMode'])) : '';
		if ($rxMode === '' || $rxMode === 'vox') {
			return false;
		}
		$tone = trim((string) $settingsTone);
		if ($tone === '' && isset($port['rxTone'])) {
			$tone = trim((string) $port['rxTone']);
		}
		if ($tone !== '') {
			return false;
		}
		$pin = isset($port['rxGPIO']) ? trim((string) $port['rxGPIO']) : '';
		if ($pin === '') {
			return true;
		}
		$resolved = self::resolvePublish($pin, isset($port['rxGPIO_active']) ? $port['rxGPIO_active'] : 'high');
		return $resolved['kind'] === 'empty' || $resolved['kind'] === 'unresolved';
	}

	public static function rebuildQuery($gpioRows, $audioRows) {
		$parts = array();
		if (is_array($gpioRows) && $gpioRows !== array()) {
			$parts[] = 'gpio_degraded=1';
		}
		if (is_array($audioRows) && $audioRows !== array()) {
			$parts[] = 'audio_degraded=1';
		}
		return implode('&', $parts);
	}

	public static function readOnlyChipInfo($binary) {
		if (basename((string) $binary) !== 'gpioinfo') {
			return 'refused: diagnostic binary must be gpioinfo';
		}
		if (!is_file($binary) || !is_executable($binary)) {
			return null;
		}
		$out = shell_exec(escapeshellarg($binary) . ' 2>&1');
		if ($out === null) {
			return null;
		}
		if (strlen($out) > 65536) {
			$out = substr($out, 0, 65536);
		}
		return $out;
	}
}
?>
