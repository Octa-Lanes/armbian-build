# Everything that turns an Armbian image into an Octimus-I one, and the base of the octimus-steam extension.
# Enabled only by userpatches/config-octimus-i.conf and userpatches/config-octimus-steam.conf.

declare -g OCTIMUS_I_DIR="${BASH_SOURCE[0]%/*}" # EXTENSION_DIR is only set inside of hooks
declare -g OCTIMUS_I_FILES="${OCTIMUS_I_DIR}/files"
declare -g OCTIMUS_I_RESOURCES="${OCTIMUS_I_DIR}/resources"
declare -g OCTIMUS_I_PASSWORDS="${USERPATCHES_PATH}/octimus-i.passwords"
declare -g OCTIMUS_I_USER_DATA_URL="https://8lanes.sgp1.digitaloceanspaces.com/hope-resource/user-data.tar.gz"

# What differs between the boards. The octimus-steam extension sets its own values.
declare -g OCTIMUS_NAME="octimus-i"
declare -g OCTIMUS_OVERLAY_DIR="${OCTIMUS_I_RESOURCES}"
declare -g OCTIMUS_OVERLAYS="rk3576-octimus-i-board" # names of .dts files, in the order in which U-Boot applies them

function extension_prepare_config__octimus_i_image_name() {
	EXTRA_IMAGE_SUFFIXES+=("_${OCTIMUS_NAME}") # the boards share the Armbian board, so their images would have the same name
}

function post_family_config__octimus_i() {
	declare -g BOOTSCRIPT="boot-octimus-i.cmd:boot.cmd"
	declare -g TZDATA="${OCTIMUS_TIMEZONE}" # the framework takes it from the build host, which is UTC in Docker
}

### User data archive

# Runs before the long compile steps, so that a missing or broken archive is known at once.
function host_dependencies_ready__octimus_i_user_data() {
	octimus_i_prepare_user_data
}

# The hook above does not run with OFFLINE_WORK=yes.
function pre_install_distribution_specific__octimus_i_user_data() {
	octimus_i_prepare_user_data
}

function octimus_i_prepare_user_data() {
	[[ -n "${OCTIMUS_I_USER_DATA_MIB}" ]] && return 0

	declare archive="${OCTIMUS_I_RESOURCES}/user-data.tar.gz"
	if [[ -f "${archive}" ]]; then
		display_alert "Checking user data archive" "${archive}" "info"
		octimus_i_measure_archive "${archive}" ||
			exit_with_error "The user data archive is damaged or incomplete; delete it to have it downloaded again" "${archive}"
		return 0
	fi

	display_alert "Downloading user data archive, about 2.7 GB" "${OCTIMUS_I_USER_DATA_URL}" "info"
	curl --fail --location --silent --show-error --retry 5 --retry-delay 5 --connect-timeout 30 \
		--continue-at - --output "${archive}.part" "${OCTIMUS_I_USER_DATA_URL}" ||
		exit_with_error "Could not download the user data archive; run the build again to resume, or put the file at" "${archive}"

	display_alert "Checking user data archive" "${archive}.part" "info"
	if ! octimus_i_measure_archive "${archive}.part"; then
		rm -f "${archive}.part"
		exit_with_error "The downloaded user data archive is damaged" "${OCTIMUS_I_USER_DATA_URL}"
	fi
	mv "${archive}.part" "${archive}"
	reset_uid_owner "${archive}"
}

# Reads the archive to its end, which proves that it is complete, and sets the partition size that fits its contents.
function octimus_i_measure_archive() {
	declare measured entries blocks
	measured="$(
		set -o pipefail
		LC_ALL=C tar --numeric-owner -tvzf "$1" |
			awk '{ entries++; blocks += /^-/ ? int(($3 + 4095) / 4096) : 1 }
				$6 == "./home/sun108/sun108-api/server.js" { found = 1 }
				END { if (!found) exit 1; print entries, blocks }'
	)" || return 1
	read -r entries blocks <<< "${measured}"
	# 10% for the reserved blocks and the inodes, 512 MiB for the journal and room to work before the first boot grows it.
	declare -g -i OCTIMUS_I_USER_DATA_MIB=$((blocks / 256 * 110 / 100 + 512))
	display_alert "User data" "${entries} entries, ${OCTIMUS_I_USER_DATA_MIB} MiB partition" "info"
}

### Root filesystem

function post_repo_customize_image__octimus_i() {
	octimus_i_install_packages
	octimus_i_create_users
	octimus_i_answer_setup_questions
	octimus_i_configure_system
}

function octimus_i_install_packages() {
	display_alert "Installing Octimus-I packages" "Kodmai updater, Node.js 18, Chromium, NGINX" "info"

	declare keyrings="${SDCARD}/usr/share/keyrings" sources="${SDCARD}/etc/apt/sources.list.d"
	run_host_command_logged curl -fsSL --retry 5 -o "${keyrings}/hopex.gpg" https://hope-apt.8lanes.co/repo_signing.gpg
	run_host_command_logged curl -fsSL --retry 5 -o "${WORKDIR}/nodesource.key" https://deb.nodesource.com/gpgkey/nodesource-repo.gpg.key
	run_host_command_logged gpg --batch --yes --dearmor -o "${keyrings}/nodesource.gpg" "${WORKDIR}/nodesource.key"
	chmod 644 "${keyrings}/hopex.gpg" "${keyrings}/nodesource.gpg"
	echo "deb [signed-by=/usr/share/keyrings/hopex.gpg] http://hope-apt.8lanes.co/ hopex main" > "${sources}/hopex.list"
	echo "deb [arch=arm64 signed-by=/usr/share/keyrings/nodesource.gpg] https://deb.nodesource.com/node_18.x nodistro main" > "${sources}/nodesource.list"
	install -m 644 "${OCTIMUS_I_FILES}/nodesource.pref" "${SDCARD}/etc/apt/preferences.d/nodejs"
	install -m 644 "${OCTIMUS_I_FILES}/chromium.pref" "${SDCARD}/etc/apt/preferences.d/chromium"

	declare -a packages=(
		cloud-guest-utils vim modemmanager ppp
		kodmai-sw-updater
		nodejs
		chromium unclutter
		nginx-full libnginx-mod-http-perl libnginx-mod-http-geoip libnginx-mod-http-xslt-filter
		libnginx-mod-mail libnginx-mod-stream-geoip libnginx-mod-nchan
		libnginx-mod-http-image-filter libnginx-mod-http-geoip2
		libnginx-mod-http-cache-purge libnginx-mod-http-fancyindex
		libnginx-mod-http-headers-more-filter libnginx-mod-http-uploadprogress
		gpiod libcjson1 gnome-remote-desktop libfdk-aac2 libvncserver1
	)
	do_with_retries 3 chroot_sdcard_apt_get_update
	do_with_retries 3 chroot_sdcard_apt_get --install-recommends install "${packages[@]}"
	chroot_sdcard "node --version | grep '^v18[.]'"
	chroot_sdcard "dpkg-query --show chromium chromium-common | grep -c 135.0.7049.84 | grep -x 2"
	do_with_retries 3 chroot_sdcard npm install --global --no-fund --no-audit --cache /tmp/npm yarn pm2
	rm -rf "${SDCARD}/tmp/npm"
}

function octimus_i_create_users() {
	display_alert "Creating user" "sun108" "info"

	# The files in the user data archive belong to uid and gid 1000.
	chroot_sdcard groupadd --gid 1000 sun108
	chroot_sdcard useradd --uid 1000 --gid 1000 --create-home --shell /bin/bash --comment sun108 sun108

	# From here on, like the first-login wizard of Armbian does.
	declare group user
	for group in sudo netdev audio video disk tty users games dialout plugdev input bluetooth systemd-journal ssh render; do
		if grep -q "^${group}:" "${SDCARD}/etc/group"; then
			chroot_sdcard usermod --append --groups "${group}" sun108
		fi
	done
	echo "sun108 ALL=(ALL) NOPASSWD: /usr/bin/psd-overlay-helper" > "${SDCARD}/etc/sudoers.d/octimus-i"
	chmod 440 "${SDCARD}/etc/sudoers.d/octimus-i"
	if [[ ! -f "${OCTIMUS_I_PASSWORDS}" ]]; then
		(
			umask 077
			for user in root sun108; do
				echo "${user}:$(openssl rand -hex 8)"
			done > "${OCTIMUS_I_PASSWORDS}"
		)
		reset_uid_owner "${OCTIMUS_I_PASSWORDS}"
		display_alert "New passwords for root and sun108 were written to" "${OCTIMUS_I_PASSWORDS}" "wrn"
	fi
	for user in root sun108; do
		grep -q "^${user}:." "${OCTIMUS_I_PASSWORDS}" || exit_with_error "No password for '${user}' in" "${OCTIMUS_I_PASSWORDS}"
	done
	chroot "${SDCARD}" /usr/sbin/chpasswd < "${OCTIMUS_I_PASSWORDS}" || exit_with_error "Could not set the passwords from" "${OCTIMUS_I_PASSWORDS}"
}

# Everything that Armbian or GNOME would otherwise ask at the first login.
function octimus_i_answer_setup_questions() {
	display_alert "Setting" "time zone ${OCTIMUS_TIMEZONE}, locale en_US.UTF-8, US keyboard" "info"

	[[ -f "${SDCARD}/usr/share/zoneinfo/${OCTIMUS_TIMEZONE}" ]] || exit_with_error "Unknown time zone in OCTIMUS_TIMEZONE" "${OCTIMUS_TIMEZONE}"
	echo "${OCTIMUS_TIMEZONE}" > "${SDCARD}/etc/timezone"
	ln -sf "/usr/share/zoneinfo/${OCTIMUS_TIMEZONE}" "${SDCARD}/etc/localtime"

	sed -i 's/^# *\(en_US.UTF-8 UTF-8\)/\1/' "${SDCARD}/etc/locale.gen"
	chroot_sdcard locale-gen en_US.UTF-8
	chroot_sdcard update-locale --reset LANG=en_US.UTF-8 LANGUAGE=en_US.UTF-8 LC_MESSAGES=en_US.UTF-8
	install -m 644 "${OCTIMUS_I_FILES}/keyboard" "${SDCARD}/etc/default/keyboard"
	chroot_sdcard usermod --shell /bin/bash root
	# In a file of its own, because the first boot of Armbian turns it off in sshd_config.
	echo "AcceptEnv LANG LC_*" > "${SDCARD}/etc/ssh/sshd_config.d/octimus-i.conf"

	# This file starts the wizard of Armbian.
	rm -f "${SDCARD}/root/.not_logged_in_yet" "${SDCARD}/root/.desktop_autologin"

	mkdir -p "${SDCARD}/etc/gdm3" "${SDCARD}/etc/dconf/db/local.d"
	install -m 644 "${OCTIMUS_I_FILES}/gdm3-custom.conf" "${SDCARD}/etc/gdm3/custom.conf"
	ln -sf /lib/systemd/system/gdm3.service "${SDCARD}/etc/systemd/system/display-manager.service"
	install -m 644 "${OCTIMUS_I_FILES}/dconf" "${SDCARD}/etc/dconf/db/local.d/50-octimus-i"
	grep -qx "system-db:local" "${SDCARD}/etc/dconf/profile/user" || exit_with_error "The desktop does not use" "/etc/dconf/db/local.d"
	chroot_sdcard dconf update
}

function octimus_i_configure_system() {
	display_alert "Configuring" "NGINX, boot logo, services, cron" "info"

	ln -sf /usr/bin/chromium "${SDCARD}/usr/bin/chromium-browser"

	run_host_command_logged tar --keep-directory-symlink -xzf "${OCTIMUS_I_RESOURCES}/gnome-remote-desktop-vnc-arm64.tar.gz" -C "${SDCARD}"
	run_host_command_logged tar --keep-directory-symlink -xzf "${OCTIMUS_I_RESOURCES}/nginx-sun108.tgz" -C "${SDCARD}"
	chroot_sdcard nginx -t

	run_host_command_logged cp -r "${OCTIMUS_I_RESOURCES}/octalanes" "${SDCARD}/usr/share/plymouth/themes/"
	declare theme="/usr/share/plymouth/themes/octalanes/octalanes.plymouth"
	chroot_sdcard update-alternatives --install /usr/share/plymouth/themes/default.plymouth default.plymouth "${theme}" 200
	chroot_sdcard update-alternatives --set default.plymouth "${theme}"
	# The framework caches the initrd by a hash of these directories, which does not include the boot logo.
	echo "# boot logo $(cat "${OCTIMUS_I_RESOURCES}/octalanes/"* | md5sum | cut -d ' ' -f 1)" > "${SDCARD}/etc/initramfs-tools/conf.d/octimus-i-boot-logo"

	declare journald="${SDCARD}/etc/systemd/journald.conf"
	sed -i 's/^#\?Storage=.*/Storage=persistent/; s/^#\?SystemMaxUse=.*/SystemMaxUse=500M/' "${journald}"
	grep -q '^Storage=persistent$' "${journald}" && grep -q '^SystemMaxUse=500M$' "${journald}" ||
		exit_with_error "Could not configure" "${journald}"

	install -m 600 "${OCTIMUS_I_FILES}/root.crontab" "${SDCARD}/tmp/root.crontab"
	install -m 600 "${OCTIMUS_I_FILES}/sun108.crontab" "${SDCARD}/tmp/sun108.crontab"
	chroot_sdcard crontab -u root /tmp/root.crontab
	chroot_sdcard crontab -u sun108 /tmp/sun108.crontab
	rm -f "${SDCARD}/tmp/root.crontab" "${SDCARD}/tmp/sun108.crontab"

	install -m 644 "${OCTIMUS_I_FILES}/tmpfiles.conf" "${SDCARD}/etc/tmpfiles.d/octimus-i.conf"
	install -m 644 "${OCTIMUS_I_FILES}/61-octimus-i-boot-disk.rules" "${SDCARD}/etc/udev/rules.d/"
	install -D -m 755 "${OCTIMUS_I_FILES}/is-on-boot-disk" "${SDCARD}/usr/local/lib/octimus-i/is-on-boot-disk"
	install -m 755 "${OCTIMUS_I_FILES}/octimus-i-grow-user-data" "${SDCARD}/usr/local/sbin/"
	install -m 644 "${OCTIMUS_I_FILES}/octimus-i-grow-user-data.service" "${OCTIMUS_I_FILES}/pm2-root.service" "${SDCARD}/etc/systemd/system/"
	# The VNC build does not know the option of this service. It runs in the session of the user instead.
	chroot_sdcard systemctl --no-reload disable gnome-remote-desktop.service
	chroot_sdcard systemctl --no-reload enable octimus-i-grow-user-data.service pm2-root.service \
		kodmai-sw-updater.service kodmai-sw-updater.timer NetworkManager-wait-online.service

	declare overlay
	for overlay in ${OCTIMUS_OVERLAYS}; do
		run_host_command_logged dtc -q -@ -I dts -O dtb -o "${SDCARD}/boot/dtb/rockchip/overlay/${overlay}.dtbo" "${OCTIMUS_OVERLAY_DIR}/${overlay}.dts"
	done
}

### Image

function prepare_image_size__octimus_i() {
	declare -i user_data_start
	user_data_start="$(sed -n 's/.*name="userdata".*start=\([0-9]*\)MiB.*/\1/p' "${OCTIMUS_I_DIR}/partition.conf")"
	# The last MiB holds the backup partition table.
	declare -g FIXED_IMAGE_SIZE=$((user_data_start + OCTIMUS_I_USER_DATA_MIB + 1))
}

function create_partition_table__octimus_i() {
	run_host_command_logged sfdisk "${SDCARD}.raw" < "${OCTIMUS_I_DIR}/partition.conf"
}

function post_create_partitions__octimus_i() {
	rootpart=3 # a local variable of prepare_partitions(), which expects the root right after the boot partition
}

function format_partitions__octimus_i() {
	check_loop_device "${LOOP}p2" # also creates the device files, which Docker does not do
	check_loop_device "${LOOP}p4"
	run_host_command_logged mkfs.ext4 -q -F -L recovery "${LOOP}p2"
	run_host_command_logged mkfs.ext4 -q -F -L userdata "${LOOP}p4"

	install -m 644 "${OCTIMUS_I_FILES}/fstab" "${SDCARD}/etc/fstab"
	mkdir -p "${SDCARD}/user-data"
}

# Last, because the file has another name afterwards.
function image_specific_armbian_env_ready__900_octimus_i() {
	declare env_file="${SDCARD}/boot/armbianEnv.txt"
	sed -i '/^overlay_prefix=/d; /^overlays=/d' "${env_file}"
	printf '%s\n' "overlay_prefix=rk3576" "overlays=${OCTIMUS_OVERLAYS}" >> "${env_file}"
	run_host_command_logged mv "${env_file}" "${SDCARD}/boot/hopeEnv.txt"
}

function pre_umount_final_image__octimus_i_user_data() {
	declare user_data="${MOUNT}/user-data"
	display_alert "Unpacking user data" "${LOOP}p4" "info"
	run_host_command_logged mount "${LOOP}p4" "${user_data}"
	run_host_command_logged tar --numeric-owner --exclude ./lost+found -xpzf "${OCTIMUS_I_RESOURCES}/user-data.tar.gz" -C "${user_data}"
	run_host_command_logged rsync -rt --chown=0:0 --exclude "user-data.tar.gz*" "${OCTIMUS_I_RESOURCES}/" "${user_data}/"

	declare home="${user_data}/home/sun108"
	chmod o+x "${home}"
	chmod -R 755 "${home}/sun108-frontend/dist" "${home}/sun108-so/dist"
	chmod +x "${home}/sun108-ota-agent/"*.sh "${home}/sun108-ota-agent/utils/redis-cli/"*.sh
	rm -rf "${home}/.config/chromium/"Singleton* "${user_data}/root/.cache/chromium"
	# The wizard wrote the locale of the original machine into these files.
	declare rc_file
	for rc_file in "${home}/.bashrc" "${home}/.xsessionrc"; do
		[[ ! -f "${rc_file}" ]] || sed -i -E 's/^(export (LANG|LANGUAGE|LC_ALL)=).*/\1en_US.UTF-8/' "${rc_file}"
	done
	echo yes > "${home}/.config/gnome-initial-setup-done"
	chown 1000:1000 "${home}/.config/gnome-initial-setup-done"
	install -D -m 644 "${OCTIMUS_I_FILES}/dump.pm2" "${user_data}/root/.pm2/dump.pm2"

	run_host_command_logged df -h "${user_data}" "${MOUNT}" "${MOUNT}/boot"
	wait_for_disk_sync "after unpacking user data"
	run_host_command_logged umount "${user_data}"
}
