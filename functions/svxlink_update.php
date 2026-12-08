 <?php
# Copyright ©2018 - Aaron Crawford, N3MBH - info(at)openrepeater(dot)com
# Licended under GPL v2 or later

/*
This script reads settings from the OpenRepeater database and builds new configuration
files for SVXLink. 
*/

function orp_last_output_line($output) {
	if (!is_string($output)) {
		return '';
	}
	$text = str_replace("\r\n", "\n", $output);
	$text = rtrim($text, "\n");
	if ($text === '') {
		return '';
	}
	$pos = strrpos($text, "\n");
	if ($pos === false) {
		return $text;
	}
	return substr($text, $pos + 1);
}

function orp_gpio_output_ok($output) {
	$last = orp_last_output_line($output);
	return $last === 'up' || $last === 'down';
}

// Repeater publish path. The seal stays in this function so a capture-missing
// config cannot keep an injected in-band template.
function orp_repeater_publish_config($svx, $config) {
	$config = $svx->applySealProbe($config);
	return $svx->sealPublishedConfig($config);
}

// Simplex publish path. Separate from the repeater function so each seal
// can be removed on its own.
function orp_simplex_publish_config($svx, $config) {
	$config = $svx->applySealProbe($config);
	return $svx->sealPublishedConfig($config);
}

function orp_failure_notice($identClip, $moduleIdConflict, $moduleConflict) {
	if (is_string($identClip) && $identClip !== '') {
		return 'ident_clip=' . rawurlencode($identClip);
	}
	if (is_string($moduleIdConflict) && $moduleIdConflict !== '') {
		return 'module_id=' . rawurlencode($moduleIdConflict);
	}
	if (!is_string($moduleConflict)) {
		$moduleConflict = '';
	}
	if (preg_match('/module ID ([0-9]+)/', $moduleConflict, $idMatch)) {
		return 'module_id=' . rawurlencode($idMatch[1]);
	}
	if (preg_match('/^module files for ([A-Za-z][A-Za-z0-9_]{0,31}) are missing/', $moduleConflict, $missing)) {
		return 'module_missing=' . rawurlencode($missing[1]);
	}
	return 'publish_failed=1';
}

if (defined('ORP_PUBLISH_LIB_ONLY')) {
	return;
}

/* ---------------------------------------------------------- */
/* SESSION, VERB, AND CSRF BEFORE ANY DATABASE OR HELPER USE */
require_once(__DIR__ . '/../includes/classes/RequestGuard.php');
RequestGuard::requireMutation();
if ((!isset($_SESSION['username'])) || (!isset($_SESSION['userID']))){
	RequestGuard::deny(401);
} else { // If they are, show the page.
/* ---------------------------------------------------------- */

// Declare Config Arrays
$config_array = array();
$config_array['GLOBAL'] = array(); // Declare empty for prioritization


/* ---------------------------------------------------------- */
/* --- LOAD CLASSES --- */

# AUTOLOAD CLASSES
require_once(rtrim($_SERVER['DOCUMENT_ROOT'], '/') . '/includes/autoloadClasses.php');

// Access database for Settings, Modules, Ports, and GPIOs
$classDB = new Database();
$settings = $classDB->get_settings();
$module = $classDB->get_modules();
$ports = $classDB->get_ports();
$gpio = $classDB->get_gpios();

$classSVXLink = new SVXLink($settings, $ports, $module);
$classSVXLinkTCL = new SVXLink_TCL($settings);
$classSVXLinkGPIO = new SVXLink_GPIO($gpio);

$degradedRows = array();
$degradedNoteRows = array();
if ($settings['orp_Mode'] !== 'advanced') {
	$degradedRows = GpioMap::degradedFunctions($ports, $gpio);
	$degradedNoteRows = $degradedRows;
	$heldTone = isset($settings['rxTone']) ? $settings['rxTone'] : '';
	$heldNoted = false;
	foreach ($ports as $port) {
		if (!$heldNoted && GpioMap::cosHeldClosed($port, $heldTone)) {
			$degradedNoteRows[] = array('function' => 'COS', 'pin' => 'held');
			$heldNoted = true;
		}
	}
	$gpioBlock = GpioMap::pttSqlBlocker($ports);
	if (is_array($gpioBlock)) {
		$pin = isset($gpioBlock['pin']) ? $gpioBlock['pin'] : '';
		$expander = (isset($gpioBlock['expander']) && $gpioBlock['expander'] === 'MCP23017') ? 'MCP23017' : 'MCP23017';
		if (!preg_match('/^[0-9]{1,4}$/', $pin)) {
			$pin = '0';
		}
		$notice = 'gpio_expander_missing=1&gpio_pin=' . rawurlencode($pin) . '&gpio_expander=' . rawurlencode($expander);
		if (isset($_SESSION["new_repeater_settings"])) {
			session_destroy();
			$url = '../login.php';
		} else {
			$url = RequestGuard::safeReturnUrl(isset($_POST['return_url']) ? $_POST['return_url'] : '');
		}
		$join = (strpos($url, '?') === false) ? '?' : '&';
		header('Location: '.$url.$join.$notice);
		exit;
	}
}

/* ---------------------------------------------------------- */
/* --- LOGIC SETTINGS --- */

$classSVXLink->delete_custom_evnets(); // Purge Previous Custom Event Files

switch ($settings['orp_Mode']) {

	###############################################
	# Repeater Setup
	###############################################

    case "repeater":

		foreach ($ports as $key => $val) {
			// Build Ports
			$config_array += $classSVXLink->build_rx($key); // Build RX
			$config_array += $classSVXLink->build_tx($key); // Build TX


			// If there is more than one port, build 1st port as repeater, and additional ports as simplex links
			if ($key == 1) {
				// Build Repeater Logic
				$new_logic_name = 'ORP_RepeaterLogic_Port' . $key;
				$new_logic_filename = $new_logic_name . '.tcl';
	
				$config_array += $classSVXLink->build_logic_repeater($new_logic_name, $key);
	
				$new_event = $classSVXLinkTCL->alias_RepeaterLogic($new_logic_name);

				$new_event = $classSVXLinkTCL->override_courtesy_tone($new_event);

				$classSVXLink->write_config($new_event, $new_logic_filename, 'text');
				
				$logicListArray = array($new_logic_name);
			
				
			} else {
				// Build Link/Simplex Logic
				$new_logic_name = 'ORP_SimplexLogic_Port' . $key;
				$new_logic_filename = $new_logic_name . '.tcl';
	
				$config_array += $classSVXLink->build_logic_simplex($new_logic_name, $key);
	
				$new_event = $classSVXLinkTCL->alias_SimplexLogic($new_logic_name);
				$classSVXLink->write_config($new_event, $new_logic_filename, 'text');

				$logicListArray[] = $new_logic_name;
					
			}
			
		}


		if (count($logicListArray) > 1) {
			// BUILD LINK SECTION
			$config_array += $classSVXLink->build_link( 'LinkSection', $logicListArray );			
		}


		// GLOBAL SETTINGS
		$config_array['GLOBAL'] += $classSVXLink->build_global();

		// Build GPIO Config
		$gpioConfigFile = $classSVXLinkGPIO->build_gpio_config();

		# Insert Logic TCL Overrides
 		$logicOverride = $classSVXLinkTCL->logic_override();


		// WRITE CONFIGURATION & TCL FILES
		// The probe is outside the publish call. Deleting the call leaves
		// the planted in-band keys in the written svxlink.conf.
		$config_array = $classSVXLink->applySealProbe($config_array);
		$config_array = orp_repeater_publish_config($classSVXLink, $config_array);
		$classSVXLink->write_config($config_array, 'svxlink.conf', 'ini');
 		$classSVXLink->write_config($logicOverride, 'Logic.tcl', 'text');
		$classSVXLink->write_config($gpioConfigFile, 'gpio.conf', 'text');

        break;


	###############################################
	# Simplex Setup
	###############################################

    case "simplex":

		foreach ($ports as $key => $val) {
			// Build Ports
			$config_array += $classSVXLink->build_rx($key); // Build RX
			$config_array += $classSVXLink->build_tx($key); // Build TX

			// Simplex Logic
			$new_logic_name = 'ORP_SimplexLogic_Port' . $key;
			$new_logic_filename = $new_logic_name . '.tcl';

			$config_array += $classSVXLink->build_logic_simplex($new_logic_name, $key, true);

			$new_event = $classSVXLinkTCL->alias_SimplexLogic($new_logic_name);
			$classSVXLink->write_config($new_event, $new_logic_filename, 'text');
		}

		// GLOBAL SETTINGS
		$config_array['GLOBAL'] += $classSVXLink->build_global();

		// Build GPIO Config
		$gpioConfigFile = $classSVXLinkGPIO->build_gpio_config();

		# Insert Logic TCL Overrides
 		$logicOverride = $classSVXLinkTCL->logic_override();

		// WRITE CONFIGURATION & TCL FILES
		$config_array = $classSVXLink->applySealProbe($config_array);
		$config_array = orp_simplex_publish_config($classSVXLink, $config_array);
		$classSVXLink->write_config($config_array, 'svxlink.conf', 'ini');
 		$classSVXLink->write_config($logicOverride, 'Logic.tcl', 'text');
		$classSVXLink->write_config($gpioConfigFile, 'gpio.conf', 'text');

        break;


	###############################################
	# Advanced Setup
	###############################################

    case "advanced":
		// Process advanced mode overrides
		$adv_results = $classDB->select_key_value('SELECT * from advanced', 'keyID', 'value');
		foreach($adv_results as $adv_key => $adv_value) {
			// Remove Window Newline characters and trim off leading and trailing whitespace.
			$advanced[$adv_key] = trim(str_replace("\r", "", $adv_value)) . "\n";
		}
	
		// WRITE CONFIGURATION & TCL FILES
		$classSVXLink->write_config($advanced['svxlink_config'], 'svxlink.conf', 'text'); // Overridden svxlink.confg
		$customLogic = '/etc/openrepeater/svxlink/local-events.d/CustomLogic.tcl';
		if (is_file($customLogic) && !is_link($customLogic)) {
			unlink($customLogic);
		}
		$classSVXLink->write_config($advanced['gpio_config'], 'gpio.conf', 'text'); // Overridden GPIO config
		$classSVXLink->write_config($classSVXLinkTCL->logic_override(), 'Logic.tcl', 'text');
        break;

}

	
/* ---------------------------------------------------------- */
/* FINISH UP */

require_once dirname(__DIR__) . '/includes/classes/PathGuard.php';
$identClip = '';
$moduleIdConflict = '';
if (!PathGuard::testFixture()) {
	$degradedNote = '/var/lib/openrepeater/staged/gpio-degraded';
	if (is_link($degradedNote)) {
		$classSVXLink->markPublishFailed();
	} elseif ($degradedNoteRows !== array()) {
		$body = GpioMap::degradedStateBody($degradedNoteRows);
		if ($body === '' || file_put_contents($degradedNote, $body) === false) {
			$classSVXLink->markPublishFailed();
		}
	} elseif (is_file($degradedNote)) {
		unlink($degradedNote);
	}
	$audioNote = '/var/lib/openrepeater/staged/audio-degraded';
	$audioRows = $classSVXLink->audioDegradedRows();
	if (is_link($audioNote)) {
		$classSVXLink->markPublishFailed();
	} elseif ($audioRows !== array()) {
		$audioBody = AudioMap::stateBody($audioRows);
		if ($audioBody === '' || file_put_contents($audioNote, $audioBody) === false) {
			$classSVXLink->markPublishFailed();
		}
	} elseif (is_file($audioNote)) {
		unlink($audioNote);
	}
}

if (!$classSVXLink->publishFailed() && !PathGuard::testFixture()) {
	$publishOut = array();
	$publishRc = 0;
	exec('sudo /usr/sbin/orp_helper config publish 2>&1', $publishOut, $publishRc);
	if ($publishRc !== 0) {
		$classSVXLink->markPublishFailed();
		$publishText = implode("\n", $publishOut);
		if (preg_match('/identification clip ([A-Za-z0-9._()-]+\.wav) is missing/', $publishText, $identMatch)) {
			$identClip = $identMatch[1];
		}
		if (preg_match('/module ID ([0-9]+) is used by/', $publishText, $idMatch)) {
			$moduleIdConflict = $idMatch[1];
		}
	}
}

$publishFailed = $classSVXLink->publishFailed();

if (!$publishFailed) {
	$classDB->set_update_flag(false);
}

if ($publishFailed) {
	$notice = orp_failure_notice($identClip, $moduleIdConflict, $classSVXLink->moduleConflict());
	if (isset($_SESSION["new_repeater_settings"])) {
		session_destroy();
		$url = '../login.php';
	} else {
		$url = RequestGuard::safeReturnUrl(isset($_POST['return_url']) ? $_POST['return_url'] : '');
	}
	$join = (strpos($url, '?') === false) ? '?' : '&';
	header('Location: '.$url.$join.$notice);
	exit;
}

// Built-in PTT and COS are GPIOD lines. The sysfs helper is only required
// when gpio.conf still names an aux pin. A failure of that helper does not
// block restart when no PTT or COS line depends on it. The test fixture
// does not call the host helper.
if (!PathGuard::testFixture()) {
	$gpioText = $classSVXLinkGPIO->build_gpio_config();
	$sysfsNeeded = preg_match('/^GPIO_(IN|OUT)_(HIGH|LOW)="[^"]*gpio[0-9]/m', $gpioText) === 1;
	if ($sysfsNeeded && GpioMap::pttOrSqlUsesGpio($ports)) {
		$gpioDown = shell_exec('sudo /usr/sbin/orp_helper svxlink gpio_down 2>&1');
		$gpioUp = shell_exec('sudo /usr/sbin/orp_helper svxlink gpio_up 2>&1');
		if (!orp_gpio_output_ok($gpioDown) || !orp_gpio_output_ok($gpioUp)) {
			$notice = 'gpio_setup_failed=1';
			$url = RequestGuard::safeReturnUrl(isset($_POST['return_url']) ? $_POST['return_url'] : '');
			$join = (strpos($url, '?') === false) ? '?' : '&';
			header('Location: '.$url.$join.$notice);
			exit;
		}
	} elseif ($sysfsNeeded) {
		shell_exec('sudo /usr/sbin/orp_helper svxlink gpio_down 2>&1');
		shell_exec('sudo /usr/sbin/orp_helper svxlink gpio_up 2>&1');
	}
	shell_exec('sudo /usr/sbin/orp_helper svxlink restart 2>&1');
}

/* WHAT PAGE TO GO BACK TO */
if (isset($_SESSION["new_repeater_settings"])) {
	// Wizard was run. Go ahead and destroy session and logout
	session_destroy();
	header('location: ../login.php');
} else {
	$done = RequestGuard::safeReturnUrl(isset($_POST['return_url']) ? $_POST['return_url'] : '');
	$notice = GpioMap::rebuildQuery($degradedRows, $classSVXLink->audioDegradedRows());
	if ($notice !== '') {
		$join = (strpos($done, '?') === false) ? '?' : '&';
		$done .= $join . $notice;
	}
	header('Location: ' . $done);
}	
?>

<?php
/* ---------------------------------------------------------- */
// SESSION CHECK TO SEE IF USER IS LOGGED IN.
 } // close ELSE to end login check from top of page
/* ---------------------------------------------------------- */
?>
