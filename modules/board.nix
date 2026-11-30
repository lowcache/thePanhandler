# The board's attack surface: only the Ethernet port and the Wi-Fi radio stay live.
{ lib, pkgs, ... }:
{
  # Devices on the four USB-A jacks stay unauthorized from first boot, so no driver binds to a
  # keyboard or a disk. The hub and the Ethernet chip sit on ports the device tree marks hardwired.
  # `make usb-open` lifts it until the next boot (phone tether).
  boot.kernelParams = [ "usbcore.authorized_default=2" ];

  boot.blacklistedKernelModules = [
    # Bluetooth
    "bluetooth"
    "hci_uart"
    "btbcm"
    "btqca"
    # HDMI and composite display, with HDMI audio and CEC
    "vc4"
    # Analog audio and the camera, all over the VideoCore interface
    "snd_bcm2835"
    "bcm2835_v4l2"
    "bcm2835_mmal_vchiq"
    "vchiq"
  ];

  # No display, so no login prompt on it.
  systemd.services."autovt@tty1".enable = false;

  # The supply browns out under boot load (2026-11-21); a lower ceiling trims the peaks.
  powerManagement.cpufreq.max = lib.mkDefault 900000;
  # cpufreq.service runs after systemd-modules-load; udev loaded the driver ~4 s too late and
  # cpupower's "no device" exit (237) counts as success, so the cap silently never applied.
  boot.kernelModules = lib.mkIf pkgs.stdenv.hostPlatform.isAarch64 [ "raspberrypi_cpufreq" ];
}
