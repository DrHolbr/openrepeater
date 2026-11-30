<?php
#####################################################################################################
# Read-only ALSA card check and the audio-degraded stand-in.
#
# svxlink 26.05.2 registers AUDIO_DEV udp:ip:port in AsyncAudioDeviceUDP.cpp.
# Capture binds that address. Playback sends to it and does not need a
# listener. The preferred ports are high: port 1 capture starts at
# udp:127.0.0.1:47901 and port 1 playback at udp:127.0.0.1:47801. Build time
# binds 127.0.0.1 and, if that port is taken, uses the next free one. The
# chosen port is written into the degraded note. The raw rate is
# CARD_SAMPLE_RATE 48000 from the GLOBAL section. With the held-closed
# squelch (VOX_THRESH=32767 and DEEMPHASIS=0) silence stays closed, so no
# packet source has to be running.
# Nothing here opens a sound card.
#####################################################################################################

class AudioMap {

	const RX_UDP_BASE = 47900;
	const TX_UDP_BASE = 47800;

	public static function procRoot() {
		$override = getenv('ORP_PROC_ASOUND');
		if (is_string($override) && $override !== '' && $override[0] === '/' && strpos($override, '..') === false && strpos($override, "\0") === false) {
			return rtrim($override, '/');
		}
		return '/proc/asound';
	}

	public static function rxFallback($portNum) {
		$used = array();
		return self::bindStandIn(self::RX_UDP_BASE, $portNum, $used);
	}

	public static function txFallback($portNum) {
		$used = array();
		return self::bindStandIn(self::TX_UDP_BASE, $portNum, $used);
	}

	// $used is the set of ports already chosen for this publish. The socket
	// is closed after the probe; svxlink binds it later.
	public static function bindStandIn($base, $portNum, &$used) {
		if (!is_array($used)) {
			$used = array();
		}
		$port = self::firstFreePort(self::udpPort($base, $portNum), $used);
		$used[$port] = true;
		return 'udp:127.0.0.1:' . $port;
	}

	// True when the configured device can capture or play. A non-ALSA device
	// is left alone. A missing card, an unreadable /proc/asound, or a name
	// that does not resolve is not present.
	public static function hasEndpoint($audioDev, $direction) {
		$parsed = self::parseDevice($audioDev);
		if ($parsed === 'non-alsa') {
			return true;
		}
		if (!is_array($parsed)) {
			return false;
		}
		$index = self::cardIndex($parsed['card']);
		if ($index === null) {
			return false;
		}
		$dirs = self::pcmDirections($index, $parsed['device']);
		if (!is_array($dirs)) {
			return false;
		}
		return !empty($dirs[$direction]);
	}

	public static function statePath() {
		$override = getenv('ORP_AUDIO_DEGRADED');
		if (is_string($override) && $override !== '' && $override[0] === '/' && strpos($override, '..') === false) {
			return $override;
		}
		$root = getenv('ORP_ROOT');
		$rel = '/var/lib/openrepeater/audio-degraded';
		if (is_string($root) && $root !== '' && $root[0] === '/' && $root !== '/' && strpos($root, '..') === false) {
			return rtrim($root, '/') . $rel;
		}
		return $rel;
	}

	public static function stateBody($rows) {
		if (!is_array($rows) || $rows === array()) {
			return '';
		}
		$lines = array();
		foreach ($rows as $row) {
			if (!is_array($row)) {
				continue;
			}
			$dir = isset($row['direction']) ? (string) $row['direction'] : '';
			$dev = isset($row['device']) ? (string) $row['device'] : '';
			$dev = str_replace(array("\r", "\n"), '', $dev);
			if (($dir !== 'RX' && $dir !== 'TX') || $dev === '' || strlen($dev) > 200) {
				continue;
			}
			if (preg_match('/^[\x20-\x7E]+$/', $dev) !== 1) {
				continue;
			}
			$fallback = isset($row['fallback']) ? (string) $row['fallback'] : '';
			if (preg_match('/^udp:127\.0\.0\.1:[0-9]+$/', $fallback) === 1) {
				$lines[] = $dir . ' ' . $dev . ' ' . $fallback;
			} else {
				$lines[] = $dir . ' ' . $dev;
			}
		}
		if ($lines === array()) {
			return '';
		}
		return implode("\n", $lines) . "\n";
	}

	public static function degradedBannerHtml() {
		$path = self::statePath();
		if (!is_string($path) || $path === '' || is_link($path) || !is_file($path)) {
			return '';
		}
		$body = file_get_contents($path);
		if (!is_string($body) || $body === '') {
			return '';
		}
		$html = '';
		foreach (preg_split("/\r\n|\n|\r/", $body) as $line) {
			if (preg_match('/^(RX|TX) (.+?)(?: (udp:127\.0\.0\.1:\d+))?$/', $line, $match) !== 1) {
				continue;
			}
			$dev = htmlspecialchars($match[2], ENT_QUOTES, 'UTF-8');
			$standIn = isset($match[3]) ? $match[3] : '';
			$where = $standIn !== '' ? ' Stand-in ' . htmlspecialchars($standIn, ENT_QUOTES, 'UTF-8') . '.' : '';
			if ($match[1] === 'RX') {
				$text = 'Audio capture device ' . $dev . ' not found: receiver audio disabled, squelch held closed.' . $where . ' Attach the sound card and rebuild.';
			} else {
				$text = 'Audio playback device ' . $dev . ' not found: transmitter audio disabled.' . $where . ' Attach the sound card and rebuild.';
			}
			$html .= '<div class="alert alert-error">' . $text . '</div>';
		}
		return $html;
	}

	private static function udpPort($base, $portNum) {
		$n = (int) $portNum;
		if ($n < 1 || $n > 99) {
			$n = 0;
		}
		return $base + $n;
	}

	// alsa:plughw:N, alsa:hw:N, and CARD=name. Anything else ALSA is unresolved.
	private static function parseDevice($audioDev) {
		$dev = trim((string) $audioDev);
		if ($dev === '') {
			return null;
		}
		if (stripos($dev, 'alsa:') === 0) {
			$dev = substr($dev, 5);
		} elseif (preg_match('/^(plughw|hw):/i', $dev) !== 1) {
			return 'non-alsa';
		}
		if (preg_match('/^(?:plug)?hw:(.+)$/i', $dev, $spec) !== 1) {
			return null;
		}
		$body = $spec[1];
		if (preg_match('/^CARD=([^,]+)(?:,DEV=(\d+))?$/i', $body, $card) === 1) {
			return array('card' => trim($card[1]), 'device' => isset($card[2]) ? (int) $card[2] : 0);
		}
		if (preg_match('/^(\d+)(?:,(\d+))?$/', $body, $card) === 1) {
			return array('card' => (int) $card[1], 'device' => isset($card[2]) ? (int) $card[2] : 0);
		}
		if (preg_match('/^([^,]+?)(?:,(\d+))?$/', $body, $card) === 1) {
			$name = trim($card[1]);
			if ($name === '' || preg_match('/^[A-Za-z0-9 _-]+$/', $name) !== 1) {
				return null;
			}
			return array('card' => $name, 'device' => isset($card[2]) ? (int) $card[2] : 0);
		}
		return null;
	}

	private static function readProc($name) {
		$root = self::procRoot();
		if ($root === '' || is_link($root) || !is_dir($root)) {
			return null;
		}
		$path = $root . '/' . $name;
		if (is_link($path) || !is_file($path)) {
			return null;
		}
		$text = file_get_contents($path);
		if (!is_string($text)) {
			return null;
		}
		if (strlen($text) > 1048576) {
			$text = substr($text, 0, 1048576);
		}
		return $text;
	}

	private static function cardIndex($card) {
		$text = self::readProc('cards');
		if ($text === null) {
			return null;
		}
		$found = array();
		foreach (preg_split("/\n/", $text) as $line) {
			if (preg_match('/^\s*(\d+)\s+\[([^\]]+)\]/', $line, $match) === 1) {
				$found[(int) $match[1]] = rtrim($match[2]);
			}
		}
		if (is_int($card) || (is_string($card) && ctype_digit($card))) {
			$index = (int) $card;
			return array_key_exists($index, $found) ? $index : null;
		}
		foreach ($found as $index => $id) {
			if ($id === (string) $card) {
				return $index;
			}
		}
		return null;
	}

	private static function streamDir($cardIndex, $device, $suffix) {
		$path = self::procRoot() . '/card' . (int) $cardIndex . '/pcm' . (int) $device . $suffix;
		return !is_link($path) && is_dir($path);
	}

	// Capture is a pcmC*D*c directory or a "capture N" substream field.
	// The PCM name is not consulted, so a device named "USB Capture" is
	// not treated as a capture stream.
	private static function pcmDirections($cardIndex, $device) {
		$text = self::readProc('pcm');
		$capture = false;
		$playback = false;
		$seen = false;
		if (is_string($text)) {
			foreach (preg_split("/\n/", $text) as $line) {
				$fields = explode(' : ', $line);
				if (!isset($fields[0]) || preg_match('/^(\d+)-(\d+):/', $fields[0], $match) !== 1) {
					continue;
				}
				if ((int) $match[1] !== (int) $cardIndex || (int) $match[2] !== (int) $device) {
					continue;
				}
				$seen = true;
				$fieldCount = count($fields);
				for ($i = 2; $i < $fieldCount; $i++) {
					$field = trim($fields[$i]);
					if (preg_match('/^capture ([1-9][0-9]*)$/', $field) === 1) {
						$capture = true;
					}
					if (preg_match('/^playback ([1-9][0-9]*)$/', $field) === 1) {
						$playback = true;
					}
				}
			}
		}
		if (self::streamDir($cardIndex, $device, 'c')) {
			$capture = true;
			$seen = true;
		}
		if (self::streamDir($cardIndex, $device, 'p')) {
			$playback = true;
			$seen = true;
		}
		if (!$seen) {
			if ($text === null) {
				return null;
			}
			return array('capture' => false, 'playback' => false);
		}
		return array('capture' => $capture, 'playback' => $playback);
	}

	private static function firstFreePort($preferred, $used) {
		$port = (int) $preferred;
		if ($port < 1024 || $port > 65535) {
			$port = self::RX_UDP_BASE + 1;
		}
		for ($step = 0; $step < 200; $step++) {
			$candidate = $port + $step;
			if ($candidate > 65535) {
				break;
			}
			if (isset($used[$candidate])) {
				continue;
			}
			if (self::udpPortFree($candidate)) {
				return $candidate;
			}
		}
		return $port;
	}

	// stream_socket_server sets SO_REUSEADDR, so it does not see a port svxlink
	// would fail to bind. socket_bind does not reuse the address.
	private static function udpPortFree($port) {
		if (!function_exists('socket_create')) {
			return false;
		}
		$sock = @socket_create(AF_INET, SOCK_DGRAM, SOL_UDP);
		if ($sock === false) {
			return false;
		}
		$ok = @socket_bind($sock, '127.0.0.1', (int) $port);
		socket_close($sock);
		return $ok === true;
	}
}
?>
