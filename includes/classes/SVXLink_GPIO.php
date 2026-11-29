<?php
#####################################################################################################
# SXVLink GPIO Config Class
#####################################################################################################

require_once __DIR__ . '/GpioMap.php';

class SVXLink_GPIO {

    private $gpioArray;
    private $gpioInHighArray = array();
    private $gpioInLowArray = array();
    private $gpioOutHighArray = array();
    private $gpioOutLowArray = array();
    

	public function __construct($gpioArray) {
		$this->gpioArray = $gpioArray;
	}



	###############################################
	# Process GPIO Pins
	###############################################

	private function process_gpio_pins() {
		
		// Loop through each GPIO in database and assign to appropriate arrays
		foreach ($this->gpioArray as $key => $val) {	
			if ($this->gpioArray[$key]['direction'] == "in") {
				if ($this->gpioArray[$key]['active'] == "low") {
					$this->gpioInLowArray[] = $this->gpioArray[$key]['gpio_num'];		
				} else {
					$this->gpioInHighArray[] = $this->gpioArray[$key]['gpio_num'];					
				}
			}
		
			if ($this->gpioArray[$key]['direction'] == "out") {
				if ($this->gpioArray[$key]['active'] == "low") {
					$this->gpioOutLowArray[] = $this->gpioArray[$key]['gpio_num'];		
				} else {
					$this->gpioOutHighArray[] = $this->gpioArray[$key]['gpio_num'];					
				}
			}
		
		}
	}



	###############################################
	# Build GPIO Config File
	###############################################


	private function sysfsToken($number, $active) {
		$resolved = GpioMap::resolvePublish($number, $active);
		if ($resolved['kind'] !== 'gpiod' || $resolved['sysfs'] === null) {
			return '';
		}
		return 'gpio' . $resolved['sysfs'];
	}

	private function sysfsList($numbers, $active) {
		$tokens = array();
		foreach ($numbers as $number) {
			$token = $this->sysfsToken($number, $active);
			if ($token !== '') {
				$tokens[] = $token;
			}
		}
		return implode(' ', $tokens);
	}

	public function build_gpio_config() {
		$this->process_gpio_pins();

		// gpioN in this file is the sysfs id the exporter writes to
		// /sys/class/gpio/export. BCM n is soc_base+n (512+n on this Pi).
		// A legacy MCP23017 id is that chip's live base plus (id-496), and
		// only when a chip label contains mcp23017. The firmware expander
		// is not that chip. A missing base is omitted rather than written raw.
		$gpioInHighString = $this->sysfsList($this->gpioInHighArray, 'high');
		$gpioInLowString = $this->sysfsList($this->gpioInLowArray, 'low');
		$gpioOutHighString = $this->sysfsList($this->gpioOutHighArray, 'high');
		$gpioOutLowString = $this->sysfsList($this->gpioOutLowArray, 'low');

		$gpioConfigFile = '
			###############################################################################
			#
			# Configuration file for the SvxLink server GPIO Pins
			#
			###############################################################################
		
			# GPIO system pin path
			# RPi/odroid/nanopi/pine64 = /sys/class/gpio, orangpi = /sys/class/gpio_sw	
			GPIO_PATH=/sys/class/gpio
		
			# Space separated list of GPIO pins that point IN and have an
			# Active HIGH state (3.3v = ON, 0v = OFF)
			GPIO_IN_HIGH="'.$gpioInHighString.'"
		
			# Space separated list of GPIO pins that point IN and have an
			# Active LOW state (0v = ON, 3.3v = OFF)
			GPIO_IN_LOW="'.$gpioInLowString.'"
		
			# Space separated list of GPIO pins that point OUT and have an
			# Active HIGH state (3.3v = ON, 0v = OFF)
			GPIO_OUT_HIGH="'.$gpioOutHighString.'"
		
			# Space separated list of GPIO pins that point OUT and have an
			# Active LOW state (0v = ON, 3.3v = OFF)
			GPIO_OUT_LOW="'.$gpioOutLowString.'"
		
			# User that should own the GPIO device files
			GPIO_USER="svxlink"
		
			# Group for the GPIO device files
			GPIO_GROUP="daemon"
		
			# File access mode for the GPIO device files
			GPIO_MODE="0664"
		';	

		#Clean up tabs/white spaces
		$gpioConfigFile = trim(preg_replace('/\t+/', '', $gpioConfigFile));

		return $gpioConfigFile;
	}


}
?>