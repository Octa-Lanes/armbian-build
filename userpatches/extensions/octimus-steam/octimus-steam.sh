# What Octimus-Steam changes on top of the octimus-i extension, and the RKDevTool flash kit.
# Enabled only by userpatches/config-octimus-steam.conf, after octimus-i.

declare -g OCTIMUS_STEAM_DIR="${BASH_SOURCE[0]%/*}"
declare -g OCTIMUS_NAME="octimus-steam"
declare -g OCTIMUS_OVERLAY_DIR="${OCTIMUS_STEAM_DIR}/overlays"
declare -g OCTIMUS_OVERLAYS="rk3576-octimus-steam-board uart-remap"

function post_repo_customize_image__octimus_steam() {
	display_alert "Configuring" "Octimus-Steam Wi-Fi and Bluetooth" "info"

	declare module_dir="${SDCARD}/lib/modules"
	[[ -n "$(find "${module_dir}" -name 'aic8800_fdrv.ko*')" && -n "$(find "${module_dir}" -name 'aic8800_bsp.ko*')" ]] ||
		exit_with_error "The SDIO Wi-Fi driver of Octimus-Steam is missing in" "${module_dir}"
	install -m 644 "${OCTIMUS_STEAM_DIR}/files/modprobe.conf" "${SDCARD}/etc/modprobe.d/octimus-steam.conf"

	[[ -x "${SDCARD}/usr/bin/btattach" ]] || chroot_sdcard_apt_get_install bluez
	chroot_sdcard test -x /usr/bin/btattach
	install -m 644 "${OCTIMUS_STEAM_DIR}/files/btattach.service" "${SDCARD}/etc/systemd/system/"
	chroot_sdcard systemctl --no-reload enable btattach.service
}

function image_specific_armbian_env_ready__500_octimus_steam_console() {
	declare env_file="${SDCARD}/boot/armbianEnv.txt"
	sed -i '/^console=/d' "${env_file}"
	echo "console=display" >> "${env_file}"
}

function post_build_image__octimus_steam_flash_kit() {
	declare -x TZ="${TZDATA}" # the build container is on UTC
	declare kit
	kit="${FINALDEST}/octimus-steam-armbian-flash-$(date +%Y%m%d)"
	display_alert "Creating RKDevTool flash kit" "${kit}" "info"
	rm -rf "${kit}"
	mkdir -p "${kit}"

	octimus_steam_make_loader "${kit}/MiniLoaderAll.bin"
	declare tool_dir="${OCTIMUS_STEAM_RKDEVTOOL_DIR:-"${OCTIMUS_STEAM_DIR}/rkdevtool"}" name
	for name in RKDevTool.exe Language bin; do
		if [[ -e "${tool_dir}/${name}" ]]; then
			run_host_command_logged cp -r "${tool_dir}/${name}" "${kit}/"
		else
			display_alert "The flash kit is incomplete: RKDevTool file not found" "${tool_dir}/${name}" "wrn"
		fi
	done

	run_host_command_logged python3 "${OCTIMUS_STEAM_DIR}/flash-kit/make-flash-kit.py" "${FINAL_IMAGE_FILE}" "${kit}" "${IMAGE_INSTALLED_KERNEL_VERSION}"
	reset_uid_owner "${kit}"
}

# The loader that puts a board in MASKROM mode into the state in which RKDevTool can write its eMMC.
function octimus_steam_make_loader() {
	declare work_dir="${WORKDIR}/octimus-steam-loader" spl
	# Not there yet when U-Boot comes from a cache.
	[[ -x "${RKBIN_DIR}/tools/boot_merger" ]] || fetch_sources_tools__rkbin_tools
	rm -rf "${work_dir}"
	mkdir -p "${work_dir}/bin"
	cp -r "${RKBIN_DIR}/rk35" "${work_dir}/bin/"
	cp "${RKBIN_DIR}/tools/boot_merger" "${work_dir}/" # it writes temporary files next to itself
	# The configuration in rkbin names an SPL version that rkbin does not contain. Use the DDR version of the image.
	spl="$(find "${work_dir}/bin/rk35" -name 'rk3576_spl_v*.bin' -printf 'bin/rk35/%f\n' | sort -V | tail -n 1)"
	sed -e "s|^FlashBoot=.*|FlashBoot=${spl}|" -e "s|^Path1=.*_ddr_.*|Path1=bin/${DDR_BLOB}|" \
		-e "s|^FlashData=.*|FlashData=bin/${DDR_BLOB}|" -e "s|^PATH=.*|PATH=loader.bin|" \
		"${work_dir}/bin/rk35/RK3576MINIALL.ini" > "${work_dir}/loader.ini"

	(cd "${work_dir}" && run_host_x86_binary_logged ./boot_merger loader.ini) || true
	if [[ -s "${work_dir}/loader.bin" ]]; then
		install -m 644 "${work_dir}/loader.bin" "$1"
	else
		display_alert "The flash kit is incomplete: could not make" "MiniLoaderAll.bin" "wrn"
	fi
}
