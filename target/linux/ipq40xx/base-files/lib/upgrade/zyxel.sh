#
# Copyright (C) 2016 lede-project.org
#
. /lib/functions.sh

zyxel_get_rootfs() {
	local rootfsdev

	if read -r cmdline < /proc/cmdline; then
		case "$cmdline" in
			*root=*)
				rootfsdev="${cmdline##*root=}"
				rootfsdev="${rootfsdev%% *}"
			;;
		esac

		echo "${rootfsdev}"
	fi
}

zyxel_do_upgrade() {
	local tar_file="$1"
	local board=$(board_name)
	local board_dir=$(tar tf "$tar_file" | grep -m 1 '^sysupgrade-.*/$')
	board_dir=${board_dir%/}

	[ -z "$board_dir" ] && echo "Upgrade failed: board directory not found!" && return 1

	case "$board" in
	zyxel,nbg6617)
		tar Oxf $tar_file ${board_dir}/kernel | mtd write - kernel

		if [ -n "$UPGRADE_BACKUP" ]; then
			tar Oxf $tar_file ${board_dir}/root | mtd -j "$UPGRADE_BACKUP" write - rootfs
		else
			tar Oxf $tar_file ${board_dir}/root | mtd write - rootfs
		fi
		;;
	zyxel,wsq50)
		# Target the partition set matching the active rootfs
		local rootfs="$(zyxel_get_rootfs)"

		[ -z "$rootfs" ] && echo "Upgrade failed: rootfs partition not found!" && return 1
		export_partdevice CI_ROOTDEV 0 || {
			echo "Upgrade failed: boot device not found!"
			return 1
		}

		case "$rootfs" in
			"$(find_mmc_part "rootfs" "$CI_ROOTDEV")")
				CI_KERNPART="kernel"
				CI_ROOTPART="rootfs"
			;;
			"$(find_mmc_part "rootfs_1" "$CI_ROOTDEV")")
				CI_KERNPART="kernel_1"
				CI_ROOTPART="rootfs_1"
			;;
			*)
				echo "Upgrade failed: rootfs partition did not match expected value!"
				return 1
			;;
		esac
		CI_DATAPART="rootfs_data"

		export EMMC_KERN_DEV="$(find_mmc_part "$CI_KERNPART" "$CI_ROOTDEV")"
		export EMMC_ROOT_DEV="$(find_mmc_part "$CI_ROOTPART" "$CI_ROOTDEV")"
		export EMMC_DATA_DEV="$(find_mmc_part "$CI_DATAPART" "$CI_ROOTDEV")"

		if [ ! -b "$EMMC_KERN_DEV" ] || [ ! -b "$EMMC_ROOT_DEV" ]; then
			echo "Upgrade failed: target block device not found!"
			return 1
		fi

		if ! tar tf "$tar_file" "${board_dir}/kernel" >/dev/null 2>&1 || \
		   ! tar tf "$tar_file" "${board_dir}/root" >/dev/null 2>&1; then
			echo "Upgrade failed: kernel or rootfs archive member not found!"
			return 1
		fi

		local kernel_size=$(tar tvf "$tar_file" "${board_dir}/kernel" 2>/dev/null | awk '{print $3}')
		local rootfs_size=$(tar tvf "$tar_file" "${board_dir}/root" 2>/dev/null | awk '{print $3}')
		local kernel_max=$(($(cat "/sys/class/block/$(basename "$EMMC_KERN_DEV")/size" 2>/dev/null || echo 0) * 512))
		local rootfs_max=$(($(cat "/sys/class/block/$(basename "$EMMC_ROOT_DEV")/size" 2>/dev/null || echo 0) * 512))

		if [ -z "$kernel_size" ] || [ -z "$rootfs_size" ] || \
		   [ "$kernel_size" -eq 0 ] || [ "$rootfs_size" -eq 0 ] || \
		   [ "$kernel_size" -gt "$kernel_max" ] || [ "$rootfs_size" -gt "$rootfs_max" ]; then
			echo "Upgrade failed: invalid kernel or rootfs image size!"
			return 1
		fi

		if ! emmc_do_upgrade "$tar_file"; then
			echo "Failed to write kernel or rootfs - halting reboot to prevent brick" >&2
			sleep infinity
		fi
		;;
	*)
		echo "Unknown board ${board} - aborting"
		return 1
		;;
	esac
}
