# AweSun Q1 (OrayOS) helper scripts

Run these as root on the Q1, next to a `jetkvm_app` built by the `build-q1` workflow
(download the `q1-jetkvm-*` artifact from the Actions run).

- `q1-install.sh install [jetkvm_app]` - copy the app to `/opt/jetkvm`, add the `jetkvm` boot
  service (procd), keep config and virtual-media images in `/opt/jetkvm/userdata` (persistent).
  Safe mode: `touch /opt/jetkvm/NOSTART`.
- `q1-install.sh lockdown` - stop and disable the vendor cloud/remote services and apply
  small hardening settings (recorded, reversible with `unlock`). Needs an SSH key installed first.
  `NTP_SERVER=<ip> sh q1-install.sh lockdown` also replaces the NTP server list.
- `q1-install.sh unlock | uninstall [--purge] | status`
- `q1-prepare.sh` - one-off helper for running `jetkvm_app` by hand (stops vendor services, removes
  the vendor USB gadget). Not needed once the service is installed.

The 3-second reset-button press still wipes the overlay (`firstboot`) and returns the unit to stock.
Nothing here touches flash partitions, U-Boot or the factory/identity data.
