<?php
// --------------------------------------------------------
// SESSION CHECK TO SEE IF USER IS LOGGED IN.
session_start();
require_once(__DIR__ . '/includes/classes/RequestGuard.php');
if (isset($_SERVER['REQUEST_METHOD']) && $_SERVER['REQUEST_METHOD'] !== 'GET' && $_SERVER['REQUEST_METHOD'] !== 'HEAD') {
	RequestGuard::requireMutation();
}
if ((!isset($_SESSION['username'])) || (!isset($_SESSION['userID']))){
	header('location: login.php'); // If they aren't logged in, send them to login page.
} elseif (!isset($_SESSION['callsign'])) {
	header('location: wizard/index.php'); // If they are logged in, but they haven't set a callsign then send them to setup wizard.
} else { // If they are logged in and have set a callsign, show the page.
// --------------------------------------------------------

################################################################################
# AUTOLOAD CLASSES
require_once(rtrim($_SERVER['DOCUMENT_ROOT'], '/') . '/includes/autoloadClasses.php');
################################################################################
$Database = new Database();

if (isset($_POST['action'])){

	if ($_POST['action'] == "changMode") {
		if ($_POST['orp_Mode'] == "advanced") {
			if ($Database->ensure_advanced_table() === true && $Database->update_existing_setting('orp_Mode', 'advanced') === true) {
				$msgText = "Advanced mode is stored. A rebuild writes this text to the repeater configuration.";
				$alert = '<div class="alert alert-success"><button type="button" class="close" data-dismiss="alert">×</button>'.$msgText.'</div>';
			} else {
				$msgText = "Advanced mode was not written. The previous rows were left unchanged.";
				$alert = '<div class="alert alert-error"><button type="button" class="close" data-dismiss="alert">×</button>'.$msgText.'</div>';
			}


		} else if ($_POST['orp_Mode'] == "repeater") {
			if ($Database->update_existing_setting('orp_Mode', 'repeater') === true) {
				$msgText = "Open Repeater has been reverted back to standard repeater mode. Please rebuild your configuration files.";
				$alert = '<div class="alert alert-success"><button type="button" class="close" data-dismiss="alert">×</button>'.$msgText.'</div>';
			} else {
				$msgText = "Repeater mode was not written. The previous rows were left unchanged.";
				$alert = '<div class="alert alert-error"><button type="button" class="close" data-dismiss="alert">×</button>'.$msgText.'</div>';
			}

		}


	} else if ($_POST['action'] == "update_advanced") {
		$advancedRows = array();
		foreach($_POST as $key=>$value){
			if ($key === 'action' || $key === 'csrf_token' || !is_string($key) || !is_string($value)) {
				continue;
			}
			if (!preg_match('/^[A-Za-z][A-Za-z0-9_]{0,63}$/', $key)) {
				continue;
			}
			$advancedRows[$key] = $value;
		}
		if ($Database->write_advanced_rows($advancedRows) === true) {
			$msgText = "The settings have been updated successfully!";
			$alert = '<div class="alert alert-success"><button type="button" class="close" data-dismiss="alert">×</button>'.$msgText.'</div>';
		} else {
			$msgText = "The advanced text was not written. The previous rows were left unchanged.";
			$alert = '<div class="alert alert-error"><button type="button" class="close" data-dismiss="alert">×</button>'.$msgText.'</div>';
		}
	}
}

?>


<?php
$pageTitle = "Advanced Setup";

//$customCSS = ""; // "file1.css, file2.css, ... "
//$customJS = ""; // "file1.js, file2.js, ... "
 
include('includes/header.php');


if (isset($alert)) { echo $alert; }


?>
<div class="alert alert-danger">
<strong>NOTE: </strong> Advanced mode is not intended for novice users. It is still under development and some functions may not work as expected. The text below is published as written. A missing Pi-Repeater board or a missing sound card does not get the degraded fallback.
</div>
<?php

switch ($settings['orp_Mode']) {
    // Advance mode set, so display advanced page
    case "advanced":
		$results = $Database->select_key_value('SELECT * from advanced', 'keyID', 'value');
		foreach($results as $adv_key => $adv_value) {
			// Remove Window Newline characters and trim off leading and trailing whitespace.
			$advanced[$adv_key] = trim(str_replace("\r", "", $adv_value)) . "\n";
		}
		
		if (isset($advanced['svxlink_config'])) {
			$svxlink_config_value = $advanced['svxlink_config'];
		} else {
			$svxlink_config_value = file_get_contents( "/etc/openrepeater/svxlink/svxlink.conf" );			
		}

		if (isset($advanced['gpio_config'])) {
			$gpio_config_value = $advanced['gpio_config'];
		} else {
			$gpio_config_value = file_get_contents( "/etc/openrepeater/svxlink/gpio.conf" );			
		}

    	?>


			<form role="form" action="advanced.php" method="post" id="advancedUpdate" name="advancedUpdate" >
			<div class="row-fluid sortable">
				<div class="box span12">
					<div class="box-header well" data-original-title>
						<h2><i class="icon-wrench"></i> Setup Advanced Mode</h2>
					</div>
					<div class="box-content">

						  <fieldset>
							<legend>Custom SVXLink Config</legend>
							  <div class="control-group">
								  <div style="width: auto; margin-right: 10px;">
								  	<textarea name="svxlink_config" class="autogrow" style="width:100%;"><?php echo $svxlink_config_value; ?></textarea>
								  	<p>Help for configuring the "svxlink.conf" file can be found <a href="http://svxlink.sourceforge.net/man/man5/svxlink.conf.5.html" target="_blank">here</a>.</p>
								  </div>
							  </div>

							<legend>Custom GPIO Config</legend>
								  	<p>This box is copied as written. A BCM line belongs in svxlink.conf as PTT_GPIOD_LINE or SQL_GPIOD_LINE on /dev/gpiochip0. A gpioN token in this box is a sysfs number, not a BCM number, and on a 6.x kernel it is not BCM N.</p>

							  <div class="control-group">
								  <div style="width: auto; margin-right: 10px;">
								  	<textarea name="gpio_config" class="autogrow" style="width:100%;"><?php echo $gpio_config_value; ?></textarea>
								  </div>
							  </div>

						  </fieldset>

						<div class="form-actions">
						  <input type="hidden" name="action" value="update_advanced">		
						  <button type="submit" class="btn btn-primary">Update Advanced Settings</button>
						</div>

					</div>
				</div><!--/span-->			
			</div><!--/row-->
			</form>   


<?php /*
			<div class="row-fluid sortable">
				<div class="box span12">
					<div class="box-header well" data-original-title>
						<h2><i class="icon-wrench"></i> TCL Override Notes</h2>
					</div>

					<div class="box-content">

					<p>The are some sections in ORP that are handled by custom TCL override functions such as the Identification and Courtesy Tones. The advance mode does not currently have provisions to override this custom file. You can still go to those pages by clicking on the links below and updating settings as desired; however, these TCL functions currently only affect RepeaterLogic. With other logics, results might not be as expected.</p>
					<p><a href="identification.php">Identification</a> | <a href="courtesy_tone.php">Courtesy Tones</a></p>

					</div>


				</div><!--/span-->
			</div><!--/row-->
*/ ?>


			<form role="form" action="advanced.php" method="post" id="modeUpdate" name="modeUpdate" >
			<div class="row-fluid sortable">
				<div class="box span12">
					<div class="box-header well" data-original-title>
						<h2><i class="icon-wrench"></i> Revert to Standard Mode</h2>
					</div>

					<div class="box-content">

					<p>By clicking the button below you can go back to standard mode. After doing so, you may need to reset some of your settings.</p>

					<div class="form-actions">
					  <input type="hidden" name="action" value="changMode">		
					  <input type="hidden" name="orp_Mode" value="repeater">		
					  <button type="submit" class="btn btn-primary">Revert to Standard Mode</button>
					</div>

					</div>


				</div><!--/span-->
			</div><!--/row-->
			</form>


    	<?php
        break;



	// Page invoked but orp mode not set to advance
	default:
    	?>
			<form role="form" action="advanced.php" method="post" id="modeUpdate" name="modeUpdate" >
			<div class="row-fluid sortable">
				<div class="box span12">
					<div class="box-header well" data-original-title>
						<h2><i class="icon-wrench"></i> Setup Advanced Mode</h2>
					</div>

					<div class="box-content">

					<p>Advanced mode isn't setup yet...would you like to do so now?</p>

					<div class="form-actions">
					  <input type="hidden" name="action" value="changMode">		
					  <input type="hidden" name="orp_Mode" value="advanced">		
					  <button type="submit" class="btn btn-primary">YES, I want to enable Advanced Mode</button>
					</div>

					</div>


				</div><!--/span-->
			</div><!--/row-->
			</form>

    	<?php	
}
?>


<?php include('includes/footer.php'); ?>

<?php
// --------------------------------------------------------
// SESSION CHECK TO SEE IF USER IS LOGGED IN.
 } // close ELSE to end login check from top of page
// --------------------------------------------------------
?>
