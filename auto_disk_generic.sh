#!/usr/bin/env bash
# 通用数据盘挂载脚本
# 挂载、清盘、只读检查和交互维护。不会自动停服务或迁移数据。

set -Eeuo pipefail
IFS=$'\n\t'

TARGET_DIR="/www"
DEVICE=""
FORMAT=0
ASSUME_YES=0
DRY_RUN=0
FS_TYPE="ext4"
BLANK=0
REBUILD=0
STATUS_ONLY=0
MAINTENANCE=0
MENU_ACTIVE=0
TARGET_GIVEN=0
PERSIST=1
BACKUP=1
MOUNT_OPTIONS=0
DEVICE_GIVEN=0
PLAN_PARTUUID=""

usage() {
    cat <<'EOF'
用法：sudo bash auto_disk_generic.sh [选项]
无参数时选择：1 挂载，2 仅清盘，3 按需卸载、清盘、重新分区、格式化并挂载，4 只读检查。
5 按 PID 请求停止占用程序，6 正常卸载一个数据挂载点，7 仅格式化一个已有数据分区。三项仅限交互终端。
菜单 1–7 结束后，输入 y 或回车返回主菜单，n 退出并保留本次状态码。选 0 直接退出。
带参数运行只执行一次，不询问是否返回菜单。
Debian/Ubuntu：无参数进入菜单时，后台静默安装缺失的基础工具；仅按需安装。
菜单 4 不修改磁盘，可能补装查询工具；菜单 1/2/3/7 写盘前按需补装 udev、fdisk、文件系统工具。
菜单 5 缺少 fuser 或 Python 时会先询问，回车取消。带参数运行时不会自动安装。
设置 DISK_AUTO_INSTALL=0 可禁止本脚本安装任何软件。安装失败请检查 APT 软件源和锁。
第 5 项需 Python 3.9+ 和 Linux pidfd 支持，只对明确选择的非 root 进程发送 SIGTERM。
第 6 项可选仅卸载，或先备份、正常卸载并核验后移除对应开机配置。不会强制卸载。
第 5、6 项均不自动继续清盘或重建。
第 7 项只接受直连数据盘的已有 Linux 数据分区（如 /dev/vdb1），不接受整盘或系统盘。
目标分区须未挂载、未被占用且无开机配置引用。仅支持空分区或单一 ext2/3/4、XFS、FAT、exFAT、NTFS 签名。
可创建 ext4（默认）、XFS 或 Btrfs。输入 FORMAT 加完整分区路径确认。该分区原数据会丢失。
不重建分区表、不修改 fstab、不自动挂载。需要使用时请另选菜单 1。--format 仍只用于空白整盘。
挂载时未传 --device、--target 会在终端提示输入（--yes 时目录用默认值）。

选项：
  -t, --target DIR       挂载目录（默认：/www）
  -d, --device DEV       指定设备或分区（如 /dev/vdb，可简写为 vdb）
      --status           只读查询设备占用及可见程序（PID、用户、程序名）
  -f, --format           初始化空盘：创建 GPT 分区和文件系统，再挂载
      --blank            恢复裸盘：清除各分区签名和分区表，不再挂载
      --blank-mount      清盘后创建 GPT 单分区，格式化并挂载（原数据丢失）
      --fs TYPE          初始化文件系统（默认：ext4；可选 xfs、btrfs）
  -y, --yes              跳过挂载和备份询问，不跳过格式化确认
      --dry-run          只检查并显示计划，不修改系统
  -h, --help             显示帮助

示例：
  sudo bash auto_disk_generic.sh
  sudo bash auto_disk_generic.sh --status -d vdb1
  sudo bash auto_disk_generic.sh --target /data --device /dev/vdb
  sudo bash auto_disk_generic.sh --blank --device /dev/vdb --dry-run
  sudo bash auto_disk_generic.sh --blank-mount -d /dev/vdb -t /data --dry-run

--status 只可搭配 --device、--dry-run；返回 0 未见引用，1 有引用/受保护或参数错误，2 检查不完整。
菜单 2、3 先报告占用，输入分区只检查后停止，不操作父盘。清盘只接受整盘。
检查程序需 fuser（psmisc）、ps（procps）和 timeout。只报告当前可见的进程快照。
菜单 4 和 --status 会单独检查未挂载设备的启动配置目录（可选 Python 3，不自动安装）。
目录进程只反映当前路径下的工作目录、程序或打开文件，不计入设备占用，不改变返回码。
--blank 只可搭配 --device、--dry-run；--blank-mount 还可指定 --target、--fs。
两者都拒绝 --yes，均不备份盘上数据，也不是整盘覆零。
仅交互菜单 3：若整盘上有可正常卸载的数据挂载点，先列清单，输入 UNMOUNT 后逐个卸载并复查。
请先停止服务写入。占用、子挂载、重复挂载或卸载失败会停止；不会强制卸载或自动重新挂载。
卸载不代表同意清盘，之后仍须输入 ERASE 加整盘路径。取消不会撤销已完成的卸载。
菜单 2/3：整盘已卸载且只有开机配置引用时，可查看详情、备份并移除对应条目或取消。
移除后重新检查，仍须另行确认清盘。之后取消清盘不会恢复已移除的配置。
带参数运行、只读检查和输入分区时不会移除配置。
第 3 项可选择只挂载本次，或按新 UUID 开机挂载并选择是否备份 fstab。
先停止写入、正常卸载并停用该盘的交换空间。请人工核对复杂或冲突的 fstab 条目。
新建分区需 sfdisk；写盘需 timeout 和支持 trigger --settle 的 udevadm。
仅等待目标盘的设备事件，每次最多 30 秒；超时请检查 lsblk -f，勿重复清盘。
普通挂载支持 ext2/3/4、XFS、Btrfs；初始化支持 ext4、XFS、Btrfs。
菜单 5/6 只维护独立直挂的 ext2/3/4、XFS、vfat、exFAT、ntfs3，不含 Btrfs。
卸载后可用菜单 1 按匹配的已有 fstab 条目重新挂载，不重复写入。冲突、手动或绑定条目拒绝复用。
仅菜单 1：未挂载的数据盘已有唯一配置、指定了不同空目录时，可选原目录、更换或取消。
更换需再次确认，强制备份 fstab，按原选项挂载并核验后只更新目录。不迁移文件，不改服务路径。
带参数运行（包括 --yes）不会更换已有挂载目录。
清盘仅支持 GPT/MBR、ext2/3/4、XFS、FAT、exFAT、NTFS 和停用的 swap 签名。
拒绝系统盘、LVM、RAID、加密映射设备；菜单 2、3 不清除 Btrfs。
目标已挂载时会核对开机配置；--yes 遇到缺失条目时报错，不自动补写。
预览后去掉 --dry-run，在终端输入 ERASE 加空格和整盘路径。
清盘或重建中途失败时先检查磁盘，不要直接重跑清盘。
提示代码：B1 参数/环境，B2 设备/占用，B3 探测，B4 取消或状态变化，
B5 写入/刷新，B6 验收。失败时先核对状态，不自动重试。
EOF
}

die() { printf '错误：%s\n' "$*" >&2; exit 1; }
log() { printf '%s\n' "$*"; }

# 仅用于人工输入。Bash 在终端上用 Readline 处理 Ctrl+H 和 DEL，非终端仍按行读取。
# IFS 由调用方决定，不统一裁剪 YES、ERASE 等精确确认词。
read_prompt() {
    # 简易终端的 Readline 会从左侧截掉长提示，先完整显示设备和操作后果。
    if [[ -t 0 && ${TERM:-dumb} == dumb && $1 == -p ]]; then
        printf '%s\n' "$2" >&2
        shift 2
        set -- -p '> ' "$@"
    fi
    read -e -r "$@"
}

# 仅无参数的 root 交互菜单调用。包名均来自固定映射，不接受设备名等用户输入。
INSTALL_PID=''
MISSING_PACKAGES=()
collect_packages() {
    local spec cmd pkg
    local -A seen=()
    MISSING_PACKAGES=()
    for spec in "$@"; do
        cmd=${spec%%:*}; pkg=${spec#*:}
        command -v "$cmd" >/dev/null 2>&1 && continue
        [[ -z ${seen[$pkg]+present} ]] || continue
        seen[$pkg]=1
        MISSING_PACKAGES+=("$pkg")
    done
}

package_names() { local IFS=' '; printf '%s' "${MISSING_PACKAGES[*]}"; }

apt_available() {
    [[ ${DISK_AUTO_INSTALL:-1} == 1 && -f /etc/debian_version ]] && command -v apt-get >/dev/null 2>&1
}

start_install() {
    # 不读取终端；不运行全系统升级，不允许移除软件包或跳过签名验证。
    DEBIAN_FRONTEND=noninteractive NEEDRESTART_MODE=l apt-get -qq -y \
        -o DPkg::Lock::Timeout=30 -o Acquire::Retries=1 \
        -o Acquire::http::Timeout=20 -o Acquire::https::Timeout=20 \
        --no-install-recommends --no-remove --no-upgrade install "${MISSING_PACKAGES[@]}" \
        </dev/null >/dev/null 2>&1 &
    INSTALL_PID=$!
}

finish_install() {
    local rc=0
    if [[ -n $INSTALL_PID ]]; then
        wait "$INSTALL_PID" || rc=$?
        INSTALL_PID=''
        hash -r
    fi
    return "$rc"
}

ensure_menu_tools() {
    local prompt=$1 answer
    shift
    collect_packages "$@"
    (( ${#MISSING_PACKAGES[@]} )) || return 0
    apt_available || die "B1 自动安装已禁用或当前系统不支持 APT，请手动安装：$(package_names)"
    if [[ $prompt == ask ]]; then
        printf '菜单 5 需要查询占用并核对进程身份。缺少软件包：%s\n' "$(package_names)" >&2
        printf '%s' '是否安装以上软件包及必要依赖？仅安装工具，不会停止进程 [y/N]：' >&2
        IFS=$' \t' read_prompt answer || answer=''
        case ${answer,,} in
            y|yes|是) printf '%s\n' '正在安装，请稍候…' >&2 ;;
            *) printf '%s\n' '已取消，未安装菜单 5 的依赖，未停止进程。' >&2; exit 0 ;;
        esac
    fi
    start_install
    finish_install || die "B1 安装失败：$(package_names)。请检查 APT 锁、网络和软件源，必要时运行 apt-get update"
    collect_packages "$@"
    (( ! ${#MISSING_PACKAGES[@]} )) || die "B1 安装后仍缺少工具，请核对软件包和 PATH：$(package_names)"
}

prepare_menu_tools() {
    local selected=$1
    if apt_available; then
        collect_packages "${base_tools[@]}"
        (( ! ${#MISSING_PACKAGES[@]} )) || die "B1 基础依赖仍缺少：$(package_names)，请检查 PATH 和 APT"
    fi
    if [[ $selected == 5 ]]; then
        ensure_menu_tools ask fuser:psmisc python3:python3
        python3 -I -B -S -c 'import os,signal,sys
if sys.version_info < (3,9) or not hasattr(os,"pidfd_open") or not hasattr(signal,"pidfd_send_signal"):
    sys.exit(1)
os.close(os.pidfd_open(os.getpid()))' </dev/null >/dev/null 2>&1 ||
            die 'B1 菜单 5 需要 Python 3.9+ 和内核 pidfd 支持。请核对系统版本和权限，不会自动升级系统'
        printf '%s\n' '菜单 5 依赖检查通过。稍后需选择 PID 并确认，才会请求进程退出。' >&2
    elif apt_available; then
        case $selected in
            2|3|4|6|7) ensure_menu_tools quiet fuser:psmisc ;;
        esac
    fi
}

show_menu() {
    printf '%s\n' '1) 挂载数据盘（默认，可复用已有开机配置或更换目录）' '2) 恢复为空白裸盘（清除数据，不挂载）' \
        '3) 按需正常卸载 → 恢复为空白裸盘 → 重新分区、格式化并挂载（清除整盘数据）' \
        '4) 查看挂载、配置引用和占用程序（不修改磁盘，自动安装开启时可能补装工具）' \
        '5) 批量请求停止占用程序（手选 PID，缺少依赖时询问安装）' \
        '6) 正常卸载数据挂载点（保留数据，可选取消开机挂载）' \
        '7) 格式化单个数据分区（仅清除该分区数据，不挂载）' '0) 退出' '' \
        '挂载：ext2/3/4、XFS、Btrfs；初始化：ext4、XFS、Btrfs。' \
        '维护 5/6：独立直挂的 ext2/3/4、XFS、vfat、exFAT、ntfs3，不含 Btrfs。' \
        '自动安装开启时，1/2/3/7 会按需补装分区、格式化或设备管理工具。' >&2
}

# 每轮独立运行：exit、设备选择、确认状态和磁盘锁都只属于本轮。
run_menu_action() (
    set -e
    case $1 in
        1) ;;
        2) BLANK=1 ;;
        3) REBUILD=1 ;;
        4) STATUS_ONLY=1 ;;
        5|6|7) MAINTENANCE=$1 ;;
        *) die 'B1 选择无效，请输入 0 至 7' ;;
    esac
    prepare_menu_tools "$1"
    run_action
)

return_to_menu() {
    local reply
    while true; do
        printf '是否返回主菜单？[Y/n]：' >&2
        IFS=$' \t' read_prompt reply || return 1
        case ${reply,,} in
            y|yes|'') return 0 ;;
            n|no) return 1 ;;
            *) printf '%s\n' '请输入 y 返回主菜单，或 n 退出。' >&2 ;;
        esac
    done
}

run_menu() {
    local choice last_status=1
    local -a base_tools
    printf '%s\n' '── 数据盘管理 ──' >&2
    if [[ ${DISK_AUTO_INSTALL:-1} != 1 ]]; then
        printf '%s\n' '自动安装依赖：已关闭（本次运行不会安装软件）' >&2
    elif apt_available; then
        printf '%s\n' '自动安装依赖：已开启（后台补装基础工具，菜单 5 的专用依赖先询问）' >&2
    else
        printf '%s\n' '自动安装依赖：不可用（需 Debian/Ubuntu 和 APT）' >&2
    fi
    printf '%s\n' '如需禁用，请在启动时运行：DISK_AUTO_INSTALL=0 bash auto_disk_generic.sh' \
        '带参数运行（如 --help、--dry-run、--status）不会自动安装软件。' '' >&2
    base_tools=(lsblk:util-linux findmnt:util-linux blkid:util-linux flock:util-linux
        wipefs:util-linux mount:mount umount:mount swapon:mount mountpoint:util-linux
        timeout:coreutils readlink:coreutils find:findutils awk:mawk ps:procps)
    if apt_available; then
        collect_packages "${base_tools[@]}"
        if (( ${#MISSING_PACKAGES[@]} )); then
            trap 'finish_install || printf "%s\n" "基础依赖安装失败，请检查 APT。" >&2' EXIT
            start_install
        fi
    fi

    while true; do
        show_menu
        IFS=$' \t' read_prompt -p '请选择 [1/2/3/4/5/6/7/0]：' choice || return "$last_status"
        case $choice in
            0) return 0 ;;
            ''|[1-7]) ;;
            *) printf '%s\n' 'B1 选择无效，请输入 0 至 7。' >&2; continue ;;
        esac

        # 后台基础安装只能由启动它的父进程等待，不在每轮重复安装。
        if finish_install; then
            trap - EXIT
            # 不用 if/|| 包裹操作，否则 Bash 会在整个操作内忽略 errexit。
            set +e
            run_menu_action "${choice:-1}"
            last_status=$?
            set -e
            if (( last_status >= 128 )); then return "$last_status"; fi
        else
            printf '错误：B1 基础依赖安装失败：%s。请检查 APT 软件源、网络和锁。\n' "$(package_names)" >&2
            last_status=1
        fi
        return_to_menu || return "$last_status"
        printf '\n── 数据盘管理 ──\n' >&2
    done
}

if (( $# == 0 )) && [[ -t 0 && -t 2 ]]; then
    [[ $EUID -eq 0 ]] || die '需要 root 权限，请使用 sudo 运行'
    MENU_ACTIVE=1
fi

while (($#)); do
    case "$1" in
        -t|--target) [[ $# -ge 2 && $2 == /* ]] || die 'B1 --target 需要绝对路径'; MOUNT_OPTIONS=1; TARGET_GIVEN=1; TARGET_DIR=$2; shift 2 ;;
        -d|--device)
            (( ! DEVICE_GIVEN )) && [[ $# -ge 2 && $2 != -* ]] || die 'B1 请只指定一个 /dev/ 设备'
            DEVICE_GIVEN=1; DEVICE=$2
            [[ $DEVICE == */* ]] || DEVICE=/dev/$DEVICE
            [[ $DEVICE == /dev/?* ]] || die 'B1 请只指定一个 /dev/ 设备'
            shift 2 ;;
        --blank) BLANK=1; shift ;;
        --blank-mount) REBUILD=1; shift ;;
        --status) STATUS_ONLY=1; shift ;;
        -f|--format) FORMAT=1; shift ;;
        --fs) [[ $# -ge 2 && $2 != -* ]] || die 'B1 --fs 缺少参数'; MOUNT_OPTIONS=1; FS_TYPE=$2; shift 2 ;;
        -y|--yes) ASSUME_YES=1; shift ;;
        --dry-run) DRY_RUN=1; shift ;;
        -h|--help) usage; exit 0 ;;
        *) die "未知选项：$1（使用 --help 查看帮助）" ;;
    esac
done
[[ $TARGET_DIR == / ]] || TARGET_DIR=${TARGET_DIR%/}
case $FS_TYPE in
    ext4|xfs|btrfs) ;;
    *) die 'B1 文件系统只支持 ext4、xfs 或 btrfs' ;;
esac

validate_action() {
    if (( STATUS_ONLY )); then
        (( ! BLANK && ! REBUILD && ! FORMAT && ! ASSUME_YES && ! MOUNT_OPTIONS )) ||
            die 'B1 --status 仅用于只读检查，只能搭配 --device、--dry-run'
    fi
    if (( BLANK || REBUILD )); then
        (( ! FORMAT && ! ASSUME_YES && !(BLANK && REBUILD) )) || die 'B1 两种清盘模式互斥，均不能搭配 --format 或 --yes'
        (( ! BLANK || ! MOUNT_OPTIONS )) || die 'B1 --blank 只能搭配 --device、--dry-run'
        if (( ! DRY_RUN )); then
            [[ -t 0 && -t 2 ]] || die 'B1 清盘需交互终端，请登录 SSH 后操作；预览加 --dry-run'
        elif [[ -z $DEVICE ]]; then
            die 'B1 预览需要 --device 指定整盘'
        fi
    fi
    [[ $EUID -eq 0 ]] || die "需要 root 权限，请使用 sudo 运行"
    command -v lsblk >/dev/null || die "缺少 lsblk（util-linux）"
    command -v findmnt >/dev/null || die "缺少 findmnt（util-linux）"
}

# 热插拔后设备名和主次设备号可能被复用；可用时同时校验内核磁盘序号。
disk_identity() {
    local DEVICE=${1:-$DEVICE} id mm seq=''
    id=$(lsblk -bdnro MAJ:MIN,SIZE,SERIAL,WWN "$DEVICE") || return 1
    mm=${id%% *}
    [[ $mm =~ ^[0-9]+:[0-9]+$ ]] || return 1
    if [[ -e /sys/dev/block/$mm/diskseq ]]; then
        read -r seq < "/sys/dev/block/$mm/diskseq" || return 1
    fi
    printf '%s:%s' "$id" "$seq"
}

lock_disk() {
    exec 9<"$DEVICE" || die 'B3 无法打开磁盘，请检查权限'
    # 刷新后 udev 可能还在短暂持有共享锁。取得独占锁后仍须重新验盘。
    flock -w 3 9 || die 'B2 设备已锁定，请检查其他磁盘操作'
}

# 选项 3 必须在清盘前检查后续分区工具；挂载已有文件系统不需要这些依赖。
check_write_tools() {
    local cmd opts
    local -a tools=(udevadm:udev fuser:psmisc)
    if (( FORMAT || REBUILD )); then tools+=(sfdisk:fdisk); fi
    if (( FORMAT || REBUILD || MAINTENANCE == 7 )); then
        case $FS_TYPE in
            ext4) tools+=(mkfs.ext4:e2fsprogs) ;;
            xfs) tools+=(mkfs.xfs:xfsprogs) ;;
            btrfs) tools+=(mkfs.btrfs:btrfs-progs) ;;
            *) die 'B1 文件系统只支持 ext4、xfs 或 btrfs' ;;
        esac
    fi
    if (( MENU_ACTIVE )) && apt_available; then ensure_menu_tools quiet "${tools[@]}"; fi
    for cmd in flock timeout udevadm fuser ps; do
        command -v "$cmd" >/dev/null || die "B1 缺少 $cmd，未写盘"
    done
    opts=$(LC_ALL=C udevadm trigger --help) || die 'B1 无法检查 udevadm，未写盘'
    [[ $opts == *--settle* && $opts == *--name-match* ]] ||
        die 'B1 udevadm 不支持定向等待，请升级 udev，未写盘'
    if (( ! DRY_RUN )); then
        timeout 5s udevadm control --ping || die 'B1 udev 服务无响应，未写盘'
    fi
    if (( FORMAT || REBUILD )); then
        command -v sfdisk >/dev/null || die 'B1 缺少 sfdisk，请安装后再初始化，未写盘'
        sfdisk --quiet --wipe never --wipe-partitions never --version >/dev/null ||
            die 'B1 sfdisk 不支持保留已有签名，请升级后再试，未写盘'
        read -r PLAN_PARTUUID < /proc/sys/kernel/random/uuid || die 'B1 无法生成分区标识，未写盘'
    fi
}

# 写盘工具已通知内核。先释放整盘锁，再只等待本次针对该盘及其分区的事件。
unlock_and_refresh() {
    local stage=$1 key=$2 rc=0
    exec 9<&-
    [[ $(disk_identity) == "$key" ]] || die "B6 ${stage}后磁盘身份变化，已停止"
    timeout 30s udevadm trigger --action=change --subsystem-match=block --name-match="$DEVICE" --settle || rc=$?
    case $rc in
        0) ;;
        124) die "B5 ${stage}后等待 $DEVICE 的 udev 事件超时（30 秒），请检查 lsblk -f，勿重复操作" ;;
        *) die "B5 ${stage}后刷新 $DEVICE 失败（$rc），请检查 udev 和 lsblk -f，勿重复操作" ;;
    esac
}

# 普通直连数据盘。把整盘和每个子设备都纳入检查，不按设备名前缀猜测。
# 必须直接调用，探测出错即退出；不要通过进程替换吞掉 lsblk 等的退出码。
probe_disk() {
    local root system_disks mounts swaps entries sources tree name mm ref entry_count source_count
    # 仅移除配置前的只读预检传候选表；实际写盘前始终重新读取生效表。
    local -a table_args=()
    if (( $# )); then table_args=(--tab-file "$1"); fi
    root=$(findmnt -nro SOURCE -T /) || die 'B3 无法确定根文件系统，请检查 findmnt /'
    root=${root%%\[*}
    [[ -b $root ]] || die 'B2 无法识别系统盘，请在宿主机上检查 findmnt /'
    system_disks=$(lsblk -snrpo NAME,TYPE "$root" | awk '$2=="disk" {print $1}') ||
        die 'B3 无法读取根设备的上游磁盘，请检查 lsblk -s'
    [[ -n $system_disks ]] || die 'B2 无法定位根设备所属磁盘，拒绝操作'
    while IFS= read -r ref; do
        [[ $DEVICE != "$ref" && ! $DEVICE -ef $ref ]] || die "B2 $DEVICE 是系统盘，请重新选盘"
    done <<< "$system_disks"

    mounts=$(findmnt -nro MAJ:MIN) || die 'B3 无法检查挂载，请检查 findmnt'
    [[ -n $mounts ]] || die 'B3 挂载列表为空，请在宿主机检查 findmnt'
    swaps=$(swapon --show=NAME --noheadings --raw) || die 'B3 无法检查交换空间，请检查 swapon --show'
    entries=$(awk 'NF && $1 !~ /^#/ {print $1}' "${1:-/etc/fstab}") || die 'B3 无法读取 /etc/fstab，请检查权限'
    sources=''
    if [[ -n $entries ]]; then
        sources=$(findmnt --fstab --evaluate -nro SOURCE "${table_args[@]}") || die 'B3 无法解析 /etc/fstab，请执行 findmnt --verify'
        # 新版 util-linux 对无法解析的条目输出空 SOURCE（旧版保留 UUID=... 原文），
        # 仅能解析出的来源行数少于有效条目数即视为存在未解析条目。
        entry_count=$(awk 'NF {n++} END {print n+0}' <<< "$entries")
        source_count=$(awk 'NF {n++} END {print n+0}' <<< "$sources")
        (( source_count == entry_count )) ||
            die 'B3 fstab 有未解析的设备标识，请执行 findmnt --verify'
    fi

    read_disk_layout
    # 所有清盘、分区和格式化入口仍必须通过严格的在线状态检查。
    while IFS=' ' read -r name _ mm _; do
        [[ $'\n'$mounts$'\n' != *$'\n'"$mm"$'\n'* ]] || die "B2 $name 仍挂载，请先停止写入并正常卸载"
        while IFS= read -r ref; do
            [[ $ref != "$name" && ! $ref -ef $name ]] || die "B2 $name 正用作 swap，请先安全停用"
        done <<< "$swaps"
        while IFS= read -r ref; do
            ref=${ref%%\[*}
            case $ref in
                UUID=*|PARTUUID=*|LABEL=*|PARTLABEL=*) die 'B3 fstab 有未解析的设备标识，请执行 findmnt --verify' ;;
            esac
            [[ $ref != "$name" && ! $ref -ef $name ]] ||
                die "B2 /etc/fstab 仍引用 $name，请先核对并注释对应行，执行 systemctl daemon-reload"
        done <<< "$sources"
    done <<< "$tree"
}

# 卸载前也检查分区归属、启动分区、映射及签名；只读结构检查不替代写盘前的 probe_disk。
# tree 由调用方局部持有，和 STATE、NODES 来自同一次 lsblk。
read_disk_layout() {
    local name kind mm ro ptype holder signatures sig rest parent table=0
    NODES=()
    STATE=''
    HAS_SIGNATURE=0
    tree=$(lsblk -bnrpo NAME,TYPE,MAJ:MIN,RO,SIZE,PARTTYPE,PARTUUID "$DEVICE") || die 'B3 无法读取磁盘结构，请检查 lsblk'
    while IFS=' ' read -r name kind mm ro _ ptype _; do
        [[ $name =~ ^/dev/[a-zA-Z0-9._+-]+$ && -b $name && $mm =~ ^[0-9]+:[0-9]+$ && $ro == 0 ]] ||
            die 'B2 设备节点异常或只读，请检查 lsblk -o NAME,TYPE,RO'
        if (( ${#NODES[@]} == 0 )); then
            [[ $name == "$DEVICE" && $kind == disk ]] || die 'B2 必须选择整盘，不能选分区或映射设备'
            DISK_KEY=$(disk_identity) || die 'B3 无法读取磁盘身份，请检查 lsblk'
            [[ $DISK_KEY == "$mm "* ]] || die 'B4 盘号变化，请重新核对设备'
        else
            [[ $kind == part ]] || die 'B2 存在上层映射，请先检查 LVM、加密或 RAID'
            parent=$(lsblk -dnro PKNAME "$name") || die "B3 无法确定 $name 的父设备"
            [[ /dev/$parent == "$DEVICE" ]] || die "B2 $name 不属于目标盘，请重新核对"
        fi
        case ${ptype,,} in
            c12a7328-f81f-11d2-ba4b-00a0c93ec93b|21686148-6449-6e6f-744e-656564454649|0xef)
                die "B2 $name 含启动分区，请人工核对系统盘" ;;
        esac
        holder=$(find "/sys/dev/block/$mm/holders" -mindepth 1 -maxdepth 1 -print -quit) ||
            die "B3 无法检查 $name 上层设备，请检查 sysfs"
        [[ -z $holder ]] || die "B2 $name 有上层设备，请先检查 lsblk"

        signatures=$(wipefs --no-act --noheadings --output TYPE,OFFSET,UUID "$name") ||
            die "B3 读取 $name 签名失败，请检查 wipefs $name"
        if [[ -n $signatures ]]; then
            HAS_SIGNATURE=1
            while IFS=' ' read -r sig rest; do
                case ${sig,,} in
                    gpt|dos|pmbr)
                        [[ $kind == disk ]] || die "B2 $name 存在嵌套分区表，请人工检查"
                        table=1 ;;
                    ext2|ext3|ext4|xfs|vfat|exfat|ntfs|swap) ;;
                    *) die "B2 $name 有复杂或不支持的签名，请人工检查 wipefs $name" ;;
                esac
            done <<< "$signatures"
        fi
        NODES+=("$name")
        STATE+="$name:$signatures;"
    done <<< "$tree"
    STATE+="$DISK_KEY:$tree"
    [[ $table == 1 || ${#NODES[@]} == 1 ]] || die 'B3 分区与签名不一致，请检查 lsblk 和 wipefs'
}

verify_blank() {
    local meta
    meta=$(lsblk -dnro PTTYPE,FSTYPE,UUID,MOUNTPOINT "$DEVICE") || die 'B6 无法验收，请检查 lsblk -f'
    [[ ${#NODES[@]} == 1 && $HAS_SIGNATURE == 0 && -z ${meta//[[:space:]]/} ]] ||
        die "B6 不是空白裸盘，请检查 lsblk -f $DEVICE 和 wipefs $DEVICE"
}

# 已挂载的目录也必须先通过路径检查，再核对开机配置。
check_target_path() {
    [[ $TARGET_DIR =~ ^(/[a-zA-Z0-9._+-]+)+$ && ! -L $TARGET_DIR &&
       $(readlink -m -- "$TARGET_DIR") == "$TARGET_DIR" ]] ||
        die 'B1 请选择规范的绝对目录（如 /data），不要用根目录、符号链接、空格或 ..'
    case $TARGET_DIR in
        /dev|/dev/*|/sys|/sys/*|/proc|/proc/*|/etc|/etc/*|/boot|/boot/*|/run|/run/*)
            die 'B2 拒绝挂载到系统目录，请改用 /data 等空目录' ;;
    esac
}

check_destination() {
    local used mounts conflict
    check_target_path
    mounts=$(findmnt -nro TARGET) || die 'B3 无法检查挂载点，请检查 findmnt'
    [[ $'\n'$mounts$'\n' != *$'\n'"$TARGET_DIR"$'\n'* ]] || die "B2 $TARGET_DIR 已挂载，请先核对"
    if [[ -e $TARGET_DIR ]]; then
        [[ -d $TARGET_DIR ]] || die "B2 $TARGET_DIR 不是目录"
        used=$(find "$TARGET_DIR" -mindepth 1 -maxdepth 1 -print -quit) || die "B3 无法检查 $TARGET_DIR"
        [[ -z $used ]] || die "B2 $TARGET_DIR 非空，请指定空目录"
    fi
    conflict=$(awk -v t="$TARGET_DIR" 'NF>=2 && $1 !~ /^#/ {sub(/\/+$/, "", $2); if ($2==t) print NR}' /etc/fstab) ||
        die 'B3 无法读取 /etc/fstab，请检查权限'
    # 仅普通挂载可进入独立的复用流程；初始化和重建永远拒绝配置冲突。
    TARGET_RECORDS=$conflict
    if [[ -n $conflict ]]; then
        [[ ${1:-0} == 1 && $FORMAT == 0 && $REBUILD == 0 ]] ||
            die "B2 /etc/fstab 已配置 $TARGET_DIR，请先核对旧条目"
    fi
}

# 交互输入挂载目录，不合格时说明原因并重新输入。参数 1 表示允许已挂载的目录。
prompt_target() {
    local reply
    while true; do
        IFS=$' \t' read_prompt -p "挂载目录（回车使用 $TARGET_DIR）：" reply || die 'B4 未收到目录，已取消'
        reply=${reply:-$TARGET_DIR}
        reply=${reply%/}
        if (( ${1:-0} )) && [[ -n $reply ]] && mountpoint -q -- "$reply"; then
            if ( TARGET_DIR=$reply; check_target_path ); then break; fi
            continue
        fi
        # 在子 shell 中检查，die 只结束子 shell。
        if ( TARGET_DIR=$reply; check_destination "${1:-0}" ); then break; fi
        log '请重新输入挂载目录'
    done
    TARGET_DIR=$reply
}

ask_yes() {
    local reply
    while true; do
        IFS=$' \t' read_prompt -p "$1 [Y/n]：" reply || die 'B4 未收到选择，已取消'
        case ${reply,,} in
            y|yes|'') printf -v "$2" '%s' 1; return 0 ;;
            n|no) printf -v "$2" '%s' 0; return 0 ;;
            *) log '请输入 y 或 n' ;;
        esac
    done
}

check_fs_capacity() {
    local size=$1 min_size
    case $FS_TYPE in
        ext4) min_size=32 ;;
        xfs) min_size=320 ;;
        btrfs) min_size=128 ;;
        *) die 'B1 文件系统只支持 ext4、xfs 或 btrfs' ;;
    esac
    if [[ ! $size =~ ^[0-9]+$ ]] || (( size < min_size * 1024 * 1024 )); then
        die "B2 $FS_TYPE 模式要求至少 $min_size MiB，请检查磁盘容量"
    fi
}

plan_rebuild() {
    local cmd size
    for cmd in "mkfs.$FS_TYPE" mount blkid mkdir; do
        command -v "$cmd" >/dev/null || die "B1 缺少 $cmd，请先安装，未清盘"
    done
    size=$(lsblk -bdnro SIZE "$DEVICE") || die 'B3 无法读取磁盘大小'
    check_fs_capacity "$size"
    if (( ! TARGET_GIVEN && ! DRY_RUN )); then
        prompt_target
    fi
    check_destination
    printf '计划：%s → 空白裸盘 → GPT 单分区 → %s → 挂载到 %s\n' "$DEVICE" "$FS_TYPE" "$TARGET_DIR" >&2
    if (( DRY_RUN )); then
        log '预览：执行时可选按 UUID 开机挂载和备份 fstab；未写入。'
        return 0
    fi
    ask_yes '写入 /etc/fstab，按新 UUID 开机挂载？（n 仅本次挂载）' PERSIST
    if (( PERSIST )); then
        ask_yes '是否先备份 /etc/fstab？（仅配置，不备份盘上数据）' BACKUP
        for cmd in mktemp cp mv rm sync sha256sum; do
            command -v "$cmd" >/dev/null || die "B1 缺少 $cmd，请先安装，未清盘"
        done
        check_fstab_write
    fi
}

# 不凭设备名判断新分区，直接从盘上核对本次创建的 GPT 分区标识。
verify_new_partition() {
    local actual
    actual=$(blkid -p -s PART_ENTRY_UUID -o value "$NEW_PART") || die "B6 读不到 $NEW_PART 的分区标识，已停止"
    [[ -n $actual && ${actual,,} == "$PLAN_PARTUUID" ]] || die "B6 $NEW_PART 不是本次创建的分区，已停止"
}

# 选项 1 和 3 共用初始化流程，始终绑定到确认过的同一块空盘。
initialize_disk() {
    local before=$STATE key=$DISK_KEY sig
    lock_disk
    probe_disk
    [[ $before == "$STATE" ]] || die 'B4 设备状态发生变化，停止初始化，请重新检查'
    verify_blank
    require_idle_disk '建立分区表前'
    # 部分 libparted 会在持锁期间等待全局队列；改用 sfdisk 一次写入并通知内核。
    # fd 9 已持有独占锁，避免工具重复上锁。禁止自动擦除签名，留给下方检查。
    printf 'label: gpt\nstart=1MiB, name=primary, uuid=%s\n' "$PLAN_PARTUUID" |
        LOCK_BLOCK_DEVICE=0 sfdisk --quiet --wipe never --wipe-partitions never "$DEVICE" ||
        die 'B5 分区失败，请检查 lsblk -f，不要重复清盘'
    unlock_and_refresh 分区 "$key"
    lock_disk
    probe_disk
    [[ $key == "$DISK_KEY" && ${#NODES[@]} == 2 ]] || die 'B6 设备变化或未找到唯一的新分区，停止格式化'
    NEW_PART=${NODES[1]}
    verify_new_partition
    sig=$(wipefs --no-act --noheadings --output TYPE "$NEW_PART") || die 'B3 无法探测新分区，请检查 wipefs'
    [[ -z $sig && $(disk_identity) == "$key" ]] || die 'B6 新分区仍有签名或磁盘已变化，停止格式化'
    require_idle_disk '分区已建立，格式化前'
    "mkfs.$FS_TYPE" "$NEW_PART" || die "B5 $NEW_PART 格式化失败，请检查 lsblk -f，勿重复清盘"
    unlock_and_refresh 格式化 "$key"
    [[ $(disk_identity) == "$key" ]] || die 'B6 磁盘身份变化，停止挂载，请检查 lsblk'
    verify_new_partition
    [[ $(blkid -p -s TYPE -o value "$NEW_PART") == "$FS_TYPE" ]] ||
        die "B6 $NEW_PART 文件系统与预期不符，停止挂载，请检查 lsblk -f"
}

check_fstab_write() {
    local opts
    [[ -f /etc/fstab && ! -L /etc/fstab && -w /etc/fstab && -w /etc ]] ||
        die 'B2 请确认 /etc/fstab 是可写普通文件，且 /etc 可写'
    opts=$(LC_ALL=C findmnt --help) || die 'B1 无法读取 findmnt 支持的选项'
    [[ $opts == *--verify* && $opts == *--tab-file* ]] || die 'B1 需要支持 --verify 和 --tab-file 的 findmnt'
}

# 仅在保存配置的子 shell 中调用，离开子 shell 时释放锁。
lock_fstab() {
    check_fstab_write
    exec 8</etc/fstab || die 'B2 无法打开 /etc/fstab，停止保存'
    flock -n 8 || die 'B2 /etc/fstab 正被其他进程修改，停止保存'
}

reload_fstab() {
    if [[ -d /run/systemd/system ]]; then
        systemctl daemon-reload || die 'B5 fstab 已保存，systemd 重载失败。请核对后执行 systemctl daemon-reload，不要重复写入。'
    fi
}

# 先验证实际挂载，再原子更新启动配置。写入失败时保留本次挂载。
save_new_mount() (
    local tmp='' backup='' original conflict pass=0
    [[ $1 =~ ^[a-fA-F0-9-]+$ ]] || die 'B6 文件系统 UUID 异常，停止保存'
    # 任一步失败都清理临时文件；失败时一并移除本次生成的未使用备份，保留原 /etc/fstab 不动。
    trap 'if (( $? != 0 )); then [[ -z $backup ]] || rm -f -- "$backup"; fi; [[ -z $tmp ]] || rm -f -- "$tmp"' EXIT
    lock_fstab
    original=$(sha256sum /etc/fstab) || die 'B3 无法校验 /etc/fstab，停止保存'
    conflict=$(awk -v t="$TARGET_DIR" -v u="UUID=$1" 'NF>=2 && $1 !~ /^#/ {sub(/\/+$/, "", $2); if ($2==t || $1==u) print NR}' /etc/fstab) ||
        die 'B3 无法读取 /etc/fstab，停止保存'
    [[ -z $conflict ]] || die 'B2 fstab 目标目录或 UUID 已存在，拒绝覆盖'
    tmp=$(mktemp /etc/.fstab.XXXXXXXX) || die 'B1 无法创建 /etc/fstab 临时文件，停止保存'
    cp -a -- /etc/fstab "$tmp" || die 'B5 无法复制 /etc/fstab 到临时文件，停止保存'
    if (( BACKUP )); then
        backup=$(mktemp /etc/fstab.backup.XXXXXXXX) || die 'B1 无法创建 /etc/fstab 备份文件，停止保存'
        cp -a -- /etc/fstab "$backup" || die 'B5 无法写入 /etc/fstab 备份，停止保存'
        printf '配置备份：%s\n' "$backup" >&2
    fi
    if [[ $FS_TYPE == ext[234] ]]; then pass=2; fi
    printf '\nUUID=%s %s %s defaults,nofail 0 %s\n' "$1" "$TARGET_DIR" "$FS_TYPE" "$pass" >> "$tmp" ||
        die 'B5 无法追加新的 fstab 条目，原配置未替换'
    findmnt --verify --verbose --tab-file "$tmp" >&2 || die 'B6 候选 fstab 验证失败，原配置未替换'
    # 旧版 coreutils 的 sync 不支持 -f，退回全局 sync。
    sync -f "$tmp" 2>/dev/null || sync || die 'B5 刷新 fstab 临时文件失败，原配置未替换'
    [[ $(sha256sum /etc/fstab) == "$original" ]] || die 'B4 fstab 已被其他进程修改，停止保存'
    mv -fT -- "$tmp" /etc/fstab || die 'B5 替换 /etc/fstab 失败，原配置未变'
    tmp=''
)

persist_mount() {
    save_new_mount "$1" || die 'B5 当前已挂载，开机配置未保存。请检查 /etc/fstab，勿重复初始化。'
    reload_fstab
}

mount_rebuilt() {
    local uuid actual
    uuid=$(blkid -p -s UUID -o value "$NEW_PART") || die 'B6 读不到 UUID，请检查 lsblk -f（若刚格式化过，勿重复清盘）'
    [[ $uuid =~ ^[a-fA-F0-9-]+$ ]] || die 'B6 UUID 异常，停止挂载'
    check_destination
    mount -t "$FS_TYPE" "$NEW_PART" "$TARGET_DIR" ||
        die "B5 挂载失败，未写入 fstab；请检查 $NEW_PART 和 $TARGET_DIR（若本次做过格式化，勿重复清盘）"
    actual=$(findmnt -nro SOURCE -M "$TARGET_DIR") || die 'B6 无法验证挂载，请检查 findmnt，未写入 fstab'
    actual=${actual%%\[*}
    [[ $actual == "$NEW_PART" || $actual -ef $NEW_PART ]] || die 'B6 实际挂载来源不符，未写入 fstab，请检查 findmnt'
    if (( PERSIST )); then
        persist_mount "$uuid"
        log "挂载成功：$NEW_PART → $TARGET_DIR（已配置按 UUID 开机挂载）"
    else
        log "挂载成功：$NEW_PART → $TARGET_DIR（仅本次，未修改 fstab）"
    fi
}

# 选分区、挂载已有文件系统和补写配置之前均须核对设备归属。
check_data_device() {
    local DEVICE=$1 root root_disks disk device_type holders mm_device ref
    [[ -b $DEVICE ]] || die "B2 不是块设备：$DEVICE"
    root=$(findmnt -nro SOURCE -T /) || die 'B3 无法确定根文件系统设备'
    root=${root%%\[*}
    [[ -b $root ]] || die 'B3 无法识别根文件系统设备，拒绝挂载'
    root_disks=$(lsblk -snrpo NAME,TYPE "$root" | awk '$2=="disk" {print $1}') ||
        die 'B3 无法检查系统盘归属'
    [[ -n $root_disks ]] || die 'B3 无法定位系统盘，拒绝挂载'
    device_type=$(lsblk -dnro TYPE "$DEVICE") || die 'B3 无法读取设备类型'
    case $device_type in
        disk) disk=$DEVICE ;;
        part)
            disk=$(lsblk -dnrpo PKNAME "$DEVICE") || die 'B3 无法定位分区父盘'
            [[ $disk == /dev/* ]] || disk=/dev/$disk
            [[ -b $disk && $(lsblk -dnro TYPE "$disk") == disk ]] || die 'B2 只支持直连磁盘分区' ;;
        *) die "B2 不支持映射设备类型：$device_type" ;;
    esac
    while IFS= read -r ref; do
        [[ -b $ref ]] || die 'B3 系统盘设备节点异常，拒绝挂载'
        [[ ! $disk -ef $ref ]] || die "B2 $DEVICE 属于系统盘 $ref，拒绝挂载"
    done <<< "$root_disks"
    mm_device=$(lsblk -dnro MAJ:MIN "$DEVICE") || die 'B3 无法读取设备号'
    [[ $mm_device =~ ^[0-9]+:[0-9]+$ ]] || die 'B3 设备号异常，停止挂载'
    [[ $(lsblk -dnro RO "$DEVICE") == 0 ]] || die "B2 $DEVICE 只读或状态不明"
    holders=$(find "/sys/dev/block/$mm_device/holders" -mindepth 1 -maxdepth 1 -print -quit) || die 'B3 无法检查上层映射'
    [[ -z $holders ]] || die 'B2 设备存在上层映射，拒绝自动挂载 LVM、RAID 或加密卷'
}

# discover 仅在菜单 1 首次核对时使用，返回 run_mount 的局部变量 other_target。
check_existing() {
    local mm mounts fs
    check_data_device "$DEVICE"
    mm=$(lsblk -dnro MAJ:MIN "$DEVICE") || die 'B3 无法读取设备号，请检查 lsblk'
    mounts=$(findmnt -nro MAJ:MIN) || die 'B3 无法检查挂载，请检查 findmnt'
    if [[ $'\n'$mounts$'\n' == *$'\n'"$mm"$'\n'* ]] || findmnt -rn -S "$DEVICE" >/dev/null; then
        die "B2 $DEVICE 已挂载，拒绝重复挂载或改写其 fstab 条目"
    elif (( $? != 1 )); then
        die "B3 无法核对 $DEVICE 的挂载状态，请检查 findmnt"
    fi
    check_config_sources "${1:-}"
    fs=$(blkid -p -s TYPE -o value "$DEVICE") || die "B3 $DEVICE 没有可识别的文件系统，请先人工核对"
    case $fs in
        ext2|ext3|ext4|xfs|btrfs) FS_TYPE=$fs ;;
        *) die "B2 不支持挂载的类型：$fs（仅支持 ext2/3/4、xfs、btrfs）" ;;
    esac
}

# 挂载与取消开机挂载都要求设备、目录一一对应；后者也用于仍在挂载的菜单 6。
check_config_sources() {
    local entries sources='' ref dest matches=0
    entries=$(awk 'NF && $1 !~ /^#/ {print $1}' /etc/fstab) || die 'B3 无法读取 /etc/fstab'
    if [[ -n $entries ]]; then
        sources=$(findmnt --fstab --evaluate -nro SOURCE,TARGET) || die 'B3 无法解析 /etc/fstab，请执行 findmnt --verify'
    fi
    while IFS=' ' read -r ref dest; do
        ref=${ref%%\[*}
        if [[ $ref == /dev/* && $ref -ef $DEVICE ]]; then
            if [[ ( $1 == reuse || $1 == remove ) && ${dest%/} == "$TARGET_DIR" ]]; then
                matches=$((matches+1)); continue
            fi
            if [[ ${1:-} == discover && $dest == /* && ${dest%/} != "$TARGET_DIR" ]]; then
                (( matches == 0 )) || die "B2 /etc/fstab 多次引用 $DEVICE，请先核对旧条目"
                other_target=${dest%/}
                [[ -n $other_target ]] || die 'B2 拒绝更换根目录的挂载配置'
                matches=1
                continue
            fi
            die "B2 /etc/fstab 已引用 $DEVICE（$dest），请先核对旧条目"
        fi
    done <<< "$sources"
    if [[ $1 == reuse || $1 == remove ]]; then
        (( matches == 1 )) || die "B2 未找到 $DEVICE → $TARGET_DIR 的唯一开机配置，请核对条目"
    fi
    if [[ ( $1 == discover || $1 == remove ) && -n $entries ]]; then
        # 即使没有匹配也要检查：未解析的条目不能被误当成可追加新配置。
        awk -v n="$(awk 'END {print NR}' <<< "$entries")" '
            NF != 2 || $1 ~ /^(UUID|PARTUUID|LABEL|PARTLABEL)=/ {bad=1}
            END {exit (bad || NR != n)}
        ' <<< "$sources" || die 'B3 开机配置无法完整解析，请先执行 findmnt --verify'
    fi
}

# 列出磁盘并标明系统盘，减少选错。
show_disks() {
    local root system_disks
    lsblk -p -e 7,11 -o NAME,SIZE,TYPE,FSTYPE,MOUNTPOINT,MODEL,SERIAL >&2 || die 'B3 无法显示磁盘列表'
    root=$(findmnt -nro SOURCE -T / || true)
    root=${root%%\[*}
    system_disks=$(lsblk -snrpo NAME,TYPE "$root" 2>/dev/null | awk '$2=="disk" {print $1}' || true)
    printf '系统盘（不要选）：%s\n' "${system_disks:-无法识别，请自行核对}" >&2
}

# 两条挂载路径使用同一套条目解析及来源检查。entry、uuid 由调用方局部持有。
check_mount_entry() {
    local current=$1 resolved
    # 先数同一目录的记录，再判断是否是允许自动挂载的条目。
    entry=$(awk -v t="$TARGET_DIR" -v fs="$FS_TYPE" '
        NF >= 2 && $1 !~ /^#/ {
            sub(/\/+$/, "", $2)
            if ($2 != t) next
            count++
            result=$1
            if (NF < 4 || ($3 != fs && $3 != "auto" && !(fs == "ntfs" && $3 == "ntfs3"))) result="INVALID"
            if ($4 ~ /(^|,)(noauto|bind|rbind|remount|move|loop|offset=[^,]*|sizelimit=[^,]*)(,|$)/) result="MANUAL"
        }
        END { if (count > 1) print "DUPLICATE"; else if (count == 1) print result }
    ' /etc/fstab) ||
        die 'B3 无法读取 /etc/fstab'
    case $entry in
        DUPLICATE) die "B2 fstab 中有多条 $TARGET_DIR 配置，请人工核对" ;;
        INVALID) die "B2 fstab 条目不完整或与已挂载的 $FS_TYPE 类型不符" ;;
        MANUAL) die 'B2 fstab 配置为 noauto 或绑定挂载，不按普通开机挂载处理' ;;
    esac
    uuid=$(blkid -p -s UUID -o value "$current") || die 'B3 无法读取当前文件系统 UUID'
    [[ $uuid =~ ^[a-fA-F0-9-]+$ ]] || die 'B3 当前 UUID 异常'
    [[ -z ${2:-} || $uuid == "$2" ]] || die "B4 $current 的文件系统 UUID 已变化，已停止"
    if [[ -n $entry ]]; then
        case $entry in
            UUID=*) [[ $entry == "UUID=$uuid" ]] || die "B2 $TARGET_DIR 的 fstab UUID 与当前设备不符" ;;
            /dev/*) [[ $entry -ef $current ]] || die "B2 $TARGET_DIR 的 fstab 设备与当前挂载不符" ;;
            PARTUUID=*|LABEL=*|PARTLABEL=*)
                resolved=$(blkid -c /dev/null -t "$entry" -o device) || die "B3 无法解析 $entry"
                [[ $resolved != *$'\n'* && $resolved -ef $current ]] || die "B2 $entry 不唯一或与当前设备不符" ;;
            *) die "B2 无法确认 fstab 来源：$entry" ;;
        esac
    fi
}

# 以下复核使用 mount_configured 保存的原配置快照，不能重新接受一个变化后的计划。
recheck_mount_plan() {
    [[ $(sha256sum < /etc/fstab) == "$original" ]] || die 'B4 开机配置发生变化，未挂载，请重新核对'
    check_existing reuse
    [[ $FS_TYPE == "$planned_type" && $(blkid -p -s UUID -o value "$DEVICE") == "$planned_uuid" ]] ||
        die 'B4 设备发生变化，未挂载，请重新核对'
    check_mount_entry "$DEVICE"
    [[ -n $entry && $uuid == "$planned_uuid" && $(blkid -c /dev/null -t "UUID=$uuid" -o device) == "$resolved" &&
       $(sha256sum < /etc/fstab) == "$original" ]] ||
        die 'B4 配置或 UUID 归属发生变化，未挂载'
}

verify_configured_mount() {
    local actual
    actual=$(findmnt -nro SOURCE -M "$TARGET_DIR") || die 'B6 无法核实挂载结果，请用菜单 4 检查，勿直接重试'
    [[ $actual != *$'\n'* && ${actual%%\[*} -ef $DEVICE && $(findmnt -nro FSTYPE -M "$TARGET_DIR") == "$planned_type" &&
       $(blkid -p -s UUID -o value "$DEVICE") == "$planned_uuid" ]] ||
        die 'B6 挂载结果与计划不符，请立即检查 findmnt，勿直接重试'
}

# 原目录即使有本地文件也不会被覆盖。只更改独立数据路径，不移动文件或子挂载。
check_retarget_paths() {
    local old=$1 new=$2 mounts point
    if ! maintenance_path "$old" || ! maintenance_path "$new"; then
        die 'B2 只允许更换普通数据目录，请人工核对系统路径'
    fi
    [[ $old != "$new" && $old != "$new/"* && $new != "$old/"* ]] ||
        die 'B2 新旧挂载目录不能相同或相互嵌套'
    mounts=$(findmnt -nro TARGET) || die 'B3 无法核对挂载目录，请检查 findmnt'
    while IFS= read -r point; do
        if [[ $point == "$old" || $point == "$old/"* || $point == "$new" || $point == "$new/"* ]]; then
            die "B2 $point 已挂载，请先用菜单 4 核对"
        fi
    done <<< "$mounts"
}

# flock 只锁住打开的文件；另一个进程可能换掉路径，甚至换成内容相同的副本。
fstab_unchanged() {
    [[ ! -L /etc/fstab && /proc/$BASHPID/fd/8 -ef /etc/fstab && $(sha256sum < /etc/fstab) == "$original" ]]
}

# 定位唯一且没有下游路径依赖的条目。更换目录时同时检查新路径。
locate_fstab_line() {
    line=$(awk -v old="$1" -v new="${2:-}" '
        function under(path, dir) {return path == dir || index(path, dir "/") == 1}
        NF && $1 !~ /^#/ {
            # 除挂载目标外，绑定挂载、交换文件等也会从第一列依赖目录。
            for (i=1; i<=2; i++) if ($i ~ /^\//) {
                if ($i ~ /\/[.][.]?(\/|$)/) exit 1
                gsub(/\/+/, "/", $i)
                sub(/\/$/, "", $i)
            }
            if (under($1, old) || index($2, old "/") == 1) exit 1
            if (new != "" && (under($1, new) || under($2, new))) exit 1
            if ($2 == old) {
                if ($4 ~ /(^|,)(x-systemd[.]automount|comment=systemd[.]automount)(,|$)/) exit 1
                print NR
            }
        }
    ' /etc/fstab) || die 'B2 存在目录依赖、冲突、非规范路径或按需挂载，请人工核对 fstab'
    [[ $line =~ ^[1-9][0-9]*$ ]] || die 'B2 无法定位唯一旧条目，请人工核对 fstab'
}

# 调用者持有锁、保存原配置摘要并负责清理 tmp；成功备份不因后续失败而删除。
stage_fstab_edit() {
    backup=$(mktemp /etc/fstab.backup.XXXXXXXX) || die 'B5 无法创建 fstab 备份，已停止'
    if ! cp -a -- /etc/fstab "$backup" || [[ $(sha256sum < "$backup") != "$original" ]]; then
        rm -f -- "$backup"
        die 'B5 fstab 备份失败或配置已变化，已停止'
    fi
    printf '配置备份：%s\n' "$backup" >&2
    tmp=$(mktemp /etc/.fstab.XXXXXXXX) || die 'B5 无法创建候选配置，已停止'
    cp -a -- "$backup" "$tmp" || die 'B5 无法复制配置属性，已停止'
}

# 始终从备份生成候选表。使用 mount -T 读取原选项，实际挂载验收通过才替换 fstab。
retarget_mount() (
    local old=$TARGET_DIR new=$1 line tmp='' backup='' attempted=0 candidate source
    command -v sed >/dev/null || die 'B1 更换挂载目录需要 sed'
    lock_fstab
    trap '
        if [[ $attempted == 1 ]]; then
            printf "挂载已尝试，请检查 findmnt -M %s 和 /etc/fstab；未自动卸载，勿直接重试。\n" "$new" >&2
        fi
        [[ -z $tmp ]] || rm -f -- "$tmp"
    ' EXIT
    fstab_unchanged || die 'B4 开机配置发生变化，未更换目录'
    locate_fstab_line "$old" "$new"
    stage_fstab_edit
    # 行号只含数字，新目录已由 check_target_path 限定字符集；保留空白、选项和注释。
    LC_ALL=C sed -E "${line}s@^([[:blank:]]*[^[:blank:]]+[[:blank:]]+)[^[:blank:]]+@\\1$new@" "$backup" > "$tmp" ||
        die 'B5 无法生成候选配置，未挂载'
    [[ $(awk -v n="$line" -v t="$new" 'NR==n && $2==t {print $1}' "$tmp") == "$entry" ]] ||
        die 'B4 候选配置与已确认条目不符，未挂载'
    candidate=$(sha256sum < "$tmp") || die 'B5 无法校验候选配置，未挂载'
    TARGET_DIR=$new
    check_destination
    mkdir -p -- "$new" || die "B2 无法创建 $new，未挂载"
    findmnt --verify --tab-file "$tmp" >&2 || die 'B6 候选 fstab 验证失败，未挂载，未替换原配置'
    source=$(findmnt --fstab --evaluate -nro SOURCE -M "$new" --tab-file "$tmp") || die 'B6 无法解析候选挂载目录，未挂载'
    [[ $source != *$'\n'* && ${source%%\[*} -ef $DEVICE ]] || die 'B6 候选挂载来源不唯一或与设备不符，未挂载'
    sync -f "$backup" "$tmp" || die 'B5 无法刷新备份和候选配置，未挂载'
    TARGET_DIR=$old
    recheck_mount_plan
    check_retarget_paths "$old" "$new"
    TARGET_DIR=$new
    check_destination
    fstab_unchanged && [[ $(sha256sum < "$tmp") == "$candidate" ]] || die 'B4 挂载前配置已变化，未挂载'
    attempted=1
    mount -i -T "$tmp" -- "$new" || die "B5 挂载 $new 失败，未替换原配置"
    verify_configured_mount
    fstab_unchanged && [[ $(sha256sum < "$tmp") == "$candidate" ]] ||
        die "B4 已挂载到 $new，但原配置或候选配置已变化，未覆盖"
    mv -fT -- "$tmp" /etc/fstab || die "B5 已挂载到 $new，但替换 fstab 失败"
    trap - EXIT
    sync -f /etc/fstab || die 'B5 fstab 已保存，但磁盘刷新失败。请核对配置和挂载，再检查是否需要重载 systemd。'
)

# 无参数沿用原配置；仅菜单 1 发现异目录的唯一条目时，传入旧目录供选择。
mount_configured() {
    local entry uuid original planned_uuid planned_type answer resolved requested=$TARGET_DIR
    local TARGET_DIR=${1:-$TARGET_DIR}
    original=$(sha256sum < /etc/fstab) || die 'B3 无法读取开机配置'
    check_existing reuse
    check_mount_entry "$DEVICE"
    [[ -n $entry ]] || die 'B4 开机配置发生变化，请重新核对'
    planned_uuid=$uuid; planned_type=$FS_TYPE
    resolved=$(blkid -c /dev/null -t "UUID=$uuid" -o device) || die 'B3 无法验证文件系统 UUID'
    [[ $resolved != *$'\n'* && $resolved -ef $DEVICE ]] || die 'B2 文件系统 UUID 不唯一或设备不符，拒绝挂载'
    if (( $# )); then
        check_retarget_paths "$TARGET_DIR" "$requested"
        printf '%s\n' '检测到已有开机挂载配置：' "设备：$DEVICE（$FS_TYPE，未挂载）" \
            "原挂载目录：$TARGET_DIR" "新挂载目录：$requested" '' \
            "1) 使用原挂载目录 $TARGET_DIR（不改配置）" \
            "2) 更换为 $requested（自动备份并更新 fstab）" '0) 取消操作' >&2
        while true; do
            IFS=$' \t' read_prompt -p '请选择 [1/2/0]（回车取消）：' answer || die 'B4 未收到选择，已取消'
            case $answer in
                0|'') log '已取消，未挂载。'; return 0 ;;
                1) break ;;
                2)
                    printf '不会迁移文件或修改服务配置。请确认服务不再依赖 %s。\n' "$TARGET_DIR" >&2
                    IFS=$' \t' read_prompt -p "确认立即挂载并将开机目录改为 $requested？[y/N]：" answer ||
                        die 'B4 未收到确认，已取消'
                    case ${answer,,} in y|yes) ;; *) log '已取消，未更换目录。'; return 0 ;; esac
                    recheck_mount_plan
                    retarget_mount "$requested"
                    reload_fstab
                    log "已挂载：$DEVICE → $requested，已更新开机配置（原目录 $TARGET_DIR）。"
                    return 0 ;;
                *) printf '请输入 1、2 或 0。\n' >&2 ;;
            esac
        done
    else
        log "已有开机配置匹配：$DEVICE（$FS_TYPE，UUID=$uuid）→ $TARGET_DIR，不改写 fstab。"
        if (( DRY_RUN )); then log '预览：将按已有配置挂载，未做更改。'; return 0; fi
        if (( ! ASSUME_YES )); then
            [[ -t 0 && -t 2 ]] || die 'B1 请在交互终端确认重新挂载，预览请加 --dry-run'
            IFS=$' \t' read_prompt -p '是否使用已有配置重新挂载？[Y/n]：' answer || die 'B4 未收到确认，已取消'
            case ${answer,,} in y|yes|'') ;; *) log '已取消，未挂载。'; return 0 ;; esac
        fi
    fi
    check_destination 1
    recheck_mount_plan
    [[ -d $TARGET_DIR ]] || die 'B2 原挂载目录不存在，请先核对并恢复空目录'
    mount -i -- "$TARGET_DIR" || die 'B5 按已有配置挂载失败，未改写 fstab，请检查 findmnt 和原配置'
    verify_configured_mount
    log "已挂载：$DEVICE → $TARGET_DIR（沿用原开机配置）"
}

# 目录已挂载时核对开机配置，缺失则在终端询问是否补写。
check_persist() {
    local src=$1 current entry uuid actual
    current=${src%%\[*}
    check_data_device "$current"
    FS_TYPE=$(findmnt -nro FSTYPE -M "$TARGET_DIR") || die 'B3 无法读取文件系统类型'
    [[ $FS_TYPE =~ ^(ext[234]|xfs|btrfs)$ ]] || die "B2 不支持的挂载类型：$FS_TYPE"
    check_mount_entry "$current"
    if [[ -n $entry ]]; then
        log "目标目录已挂载 $current，fstab 来源和类型匹配：$TARGET_DIR"
        return 0
    fi
    log "警告：$TARGET_DIR 已挂载 $current，但 /etc/fstab 没有对应条目，重启后可能不会自动挂载"
    (( ! ASSUME_YES )) || die 'B2 --yes 不自动补写缺失的开机配置，请交互运行'
    if (( DRY_RUN )); then
        log 'dry-run：缺少开机配置；交互运行后可选择补写，未修改配置'
        return 0
    fi
    [[ -t 0 && -t 2 ]] || die 'B2 缺少开机配置，请在交互终端核对并补写'
    [[ $src == "$current" ]] || die 'B2 子卷或绑定挂载不自动补写，请人工核对'
    check_fstab_write
    ask_yes '是否现在写入 /etc/fstab？' PERSIST
    (( PERSIST )) || return 0
    ask_yes '是否先备份 /etc/fstab？' BACKUP
    check_target_path
    check_data_device "$current"
    actual=$(findmnt -nro SOURCE -M "$TARGET_DIR") || die 'B4 挂载状态已变化，停止保存'
    [[ $actual == "$src" && $(blkid -p -s UUID -o value "$current") == "$uuid" ]] || die 'B4 挂载来源或 UUID 已变化，停止保存'
    persist_mount "$uuid"
    log "已补写开机挂载：$current → $TARGET_DIR"
}

# 只读检查与写入流程分离。下列报告函数共享 inspect_usage 的局部状态；
# 只读查询不取得磁盘锁、不执行 probe_disk 或任何修改命令。
usage_error() {
    printf 'B3 检查不完整：%s。未操作，请核对后重试。\n' "$*" >&2
    if (( STATUS_ONLY )); then exit 2; fi
    exit 1
}

# 只显示用户名和程序名，不输出可能含密码的命令行或文件路径。
print_usage_pids() {
    local label=$1 csv=$2 expected=$3 rows pid account comm reported=0
    printf '  %s：PID  用户  程序名\n' "$label"
    rows=$(LC_ALL=C ps -o pid=,user:24=,comm= -p "$csv") || rows=''
    while IFS=' ' read -r pid account comm; do
        [[ $pid =~ ^[1-9][0-9]*$ && -n $comm ]] || continue
        LC_ALL=C printf '    %s  %q  %q\n' "$pid" "$account" "$comm"
        reported=$((reported+1))
    done <<< "$rows"
    if (( reported != expected )); then
        printf '  部分进程已退出或无法读取，原 PID：%s\n' "$csv"
        return 1
    fi
}

# 未挂载时不能对配置目录用 fuser -m，否则会列出整个父文件系统的进程。
# 目录查询仅作提示，不能设置磁盘的 busy / incomplete 或影响写盘前检查。
report_directory_usage() {
    local dir=$1 location source_path mount_path mount_type ids rc=0
    local -a directory_pids=()
    printf '  目录占用：%s（独立检查，不计入设备占用）\n' "$dir"
    if [[ ! $dir =~ ^(/[a-zA-Z0-9._+-]+)+$ || $dir/ == */../* || $dir/ == */./* ]]; then
        printf '    根目录或非常规路径，未检查。\n'
        return 0
    fi
    # findmnt -T 和目录属性查询都可能触发按需挂载，先只读已有挂载表快照。
    while IFS=' ' read -r _ mount_path _ mount_type; do
        if [[ $mount_type == autofs && ( $mount_path == / || $dir == "$mount_path" || $dir == "$mount_path/"* ) ]]; then
            printf '    为避免触发自动挂载，跳过目录检查（autofs：%s）。\n' "$mount_path"
            return 0
        fi
    done <<< "$2"
    if ! command -v timeout >/dev/null ||
       ! location=$(timeout 4s findmnt -nro SOURCE,TARGET -T "$dir" 2>/dev/null); then
        printf '    目录不存在或无法确认当前来源，未检查。\n'
        return 0
    fi
    IFS=' ' read -r source_path mount_path <<< "$location"
    if [[ -z $source_path || $mount_path != /* || $location == *$'\n'* ]]; then
        printf '    目录来源不明确，未检查。\n'
        return 0
    fi
    printf '    当前来源 %s，挂载点 %s。\n' "$source_path" "$mount_path"
    if [[ $mount_path == / ]]; then
        printf '    该目录当前位于根文件系统上。\n'
    fi
    if ! command -v python3 >/dev/null || ! command -v ps >/dev/null; then
        printf '    未检查目录进程：需要 python3 和 ps。\n'
        return 0
    fi
    # 一次遍历可见进程，不递归读取网站目录。仅返回数字 PID，不泄露文件名。
    ids=$(timeout 8s python3 -I -B -S - "$dir" 2>/dev/null <<'DIR_HELPER'
import os
import sys

directory = sys.argv[1]
if not os.path.isdir(directory) or os.path.realpath(directory) != directory:
    sys.exit(3)
namespace = os.readlink('/proc/self/ns/mnt')
prefix = directory + '/'

def matches(link):
    try:
        path = os.readlink(link)
    except FileNotFoundError:
        return False
    return path == directory or path.startswith(prefix)

def uses_directory(proc):
    if os.readlink(proc + '/ns/mnt') != namespace:
        return False
    if matches(proc + '/cwd') or matches(proc + '/exe'):
        return True
    with os.scandir(proc + '/fd') as fds:
        return any(matches(fd.path) for fd in fds)

pids = []
partial = False
for pid in os.listdir('/proc'):
    if not pid.isdigit() or int(pid) in (os.getpid(), os.getppid()):
        continue
    try:
        if uses_directory('/proc/' + pid):
            pids.append(pid)
    except (FileNotFoundError, ProcessLookupError):
        continue
    except OSError:
        partial = True
print(','.join(pids))
sys.exit(2 if partial else 0)
DIR_HELPER
    ) || rc=$?
    case $rc in
        0|2) ;;
        3) printf '    路径不是实际目录或含符号链接，未检查。\n'; return 0 ;;
        124) printf '    目录查询超时，无法确认占用。\n'; return 0 ;;
        *) printf '    目录查询失败，无法确认占用。\n'; return 0 ;;
    esac
    if [[ -n $ids && $ids =~ ^[1-9][0-9]*(,[1-9][0-9]*)*$ ]]; then
        IFS=, read -ra directory_pids <<< "$ids"
        print_usage_pids '  使用当前目录或其子目录' "$ids" "${#directory_pids[@]}" || rc=2
    elif [[ -n $ids ]]; then
        rc=2
    elif (( rc == 0 )); then
        printf '    同一挂载命名空间内未发现使用此目录或子目录的可见进程。\n'
    fi
    if (( rc == 2 )); then printf '    目录查询不完整，部分进程无法核验。\n'; fi
}

# fuser 的标准输出只有 PID；标准错误含文件名和访问标志，不能混在一起解析。
# 退出 1 且无任何输出通常表示无匹配，出现诊断则按检查失败处理。
usage_processes() {
    local label=$1 raw ids diag rc=0 pid csv='' own='' skipped=0
    local -a pid_list=()
    shift
    if [[ ${1:-} == --own-lock ]]; then own=$BASHPID; shift; fi
    if (( ! tools_ok )); then
        if (( STATUS_ONLY )); then printf '  %s：缺少工具，无法确认。\n' "$label"; fi
        return 0
    fi
    raw=$( {
        # 查询子 shell、timeout 及 fuser 不得继承磁盘锁；父进程仍持锁。
        exec 9<&- 8<&-
        ids=$(LC_ALL=C timeout 12s fuser "$@") || rc=$?
        printf '\nPIDS:%s' "$ids"
        exit "$rc"
    } 2>&1 ) || rc=$?
    ids=${raw##*$'\nPIDS:'}
    diag=${raw%$'\nPIDS:'*}
    if (( rc == 1 )) && [[ -z $ids && -z $diag ]]; then
        if [[ ${1:-} == -m ]]; then
            printf '  文件系统占用：未查到可见进程，文件系统仍已挂载。\n'
        elif (( STATUS_ONLY )); then
            printf '  设备占用：未发现直接打开设备的可见进程。\n'
        fi
        return 0
    fi
    if (( rc != 0 )) || [[ ! $ids =~ ^[[:blank:][:digit:]]+$ ]]; then
        printf '  %s：fuser 查询异常（状态 %s）\n' "$label" "$rc"
        incomplete=1
        return 0
    fi
    diag=${diag%$'\n'}
    if [[ -n $own && -n $diag && ! $diag =~ ^"$1":[[:blank:]ceFfrm.]*$ ]]; then
        incomplete=1; return 0
    fi
    IFS=$' \t' read -ra pid_list <<< "$ids"
    for pid in "${pid_list[@]}"; do
        [[ $pid =~ ^[1-9][0-9]*$ ]] || { incomplete=1; return 0; }
        if [[ $pid == "$own" && $1 == "$DEVICE" ]]; then skipped=1; continue; fi
        csv+=${csv:+,}$pid
    done
    if (( skipped )) && [[ -z $csv ]]; then return 0; fi
    [[ -n $csv ]] || { incomplete=1; return 0; }
    busy=1
    if (( STATUS_ONLY )); then reasons+=("$name：$label"); fi
    print_usage_pids "$label" "$csv" "$(( ${#pid_list[@]} - skipped ))" || incomplete=1
}

# 每次写入前重新检查整盘及所有分区。仅排除持有本盘 fd 9 的当前 Bash。
require_idle_disk() {
    local stage=$1 node busy=0 incomplete=0 tools_ok=1
    [[ /proc/$BASHPID/fd/9 -ef $DEVICE ]] || die "B4 ${stage}无法核实原盘锁，停止写入，请检查 lsblk -f"
    for node in "${NODES[@]}"; do
        usage_processes "直接打开 $node" --own-lock "$node"
    done
    (( ! incomplete )) || die "B3 ${stage}占用检查不完整，停止写入。请核对磁盘现状，勿直接重试"
    (( ! busy )) || die "B2 ${stage}发现程序占用，停止写入。请用菜单 4 核对，勿直接重试"
    [[ $(disk_identity) == "$DISK_KEY" ]] || die "B4 ${stage}磁盘身份变化，已停止，请检查 lsblk -f"
}

# 保留原有拦截条件；只有状态报告需要逐项汇总原因。
protect_usage() {
    busy=1
    if (( STATUS_ONLY )); then reasons+=("$1"); fi
}

inspect_usage() {
    local kind=$1 disk=$DEVICE parent root roots snapshot mounts swaps count entries=''
    local name type mm ro size fs ref dst holder target point checked cmd src mounted_fs other_btrfs actual
    local columns=MAJ:MIN,TARGET,SOURCE,FSTYPE mid fsroot raw_src
    local entry_lines busy=0 incomplete=0 tools_ok=1 first=1
    local mounted configured swapping config_ok=1
    local -a reasons=()
    for cmd in fuser ps timeout; do
        if ! command -v "$cmd" >/dev/null; then
            printf '  缺少 %s，无法列出程序（需 psmisc、procps、coreutils）。\n' "$cmd"
            tools_ok=0; incomplete=1
        fi
    done
    if [[ $kind == part ]]; then
        parent=$(lsblk -dnro PKNAME "$DEVICE") || usage_error '无法读取父盘'
        [[ $parent =~ ^[a-zA-Z0-9._+-]+$ ]] || usage_error '分区归属不明确'
        disk=/dev/$parent
        [[ $(lsblk -dnro TYPE "$disk") == disk ]] || usage_error '不是直连磁盘分区'
        printf '检查范围：仅分区 %s（所属磁盘 %s）\n' "$DEVICE" "$disk"
        snapshot=$(lsblk -dnrpo NAME,TYPE,MAJ:MIN,RO,SIZE,FSTYPE "$DEVICE") || usage_error '无法读取分区'
    else
        printf '检查范围：整盘 %s 及其分区\n' "$DEVICE"
        snapshot=$(lsblk -nrpo NAME,TYPE,MAJ:MIN,RO,SIZE,FSTYPE "$DEVICE") || usage_error '无法读取磁盘结构'
    fi
    root=$(findmnt -nro SOURCE -T /) || usage_error '无法读取根挂载来源'
    root=${root%%\[*}
    [[ -b $root ]] || usage_error '根设备不是可识别的块设备'
    roots=$(lsblk -snrpo NAME,TYPE "$root" | awk '$2=="disk" {print $1}') || usage_error '无法追溯系统盘'
    [[ -n $roots ]] || usage_error '无法确定系统盘'
    while IFS= read -r ref; do
        if [[ $disk == "$ref" || $disk -ef $ref ]]; then
            printf '受保护：目标属于系统盘 %s。\n' "$ref"
            protect_usage "$disk：系统盘"
        fi
    done <<< "$roots"
    if [[ ${3:-} == plan-unmount ]]; then columns+=,ID,FSROOT; fi
    mounts=$(findmnt -rn -o "$columns") || usage_error '无法读取挂载表'
    [[ -n $mounts ]] || usage_error '挂载表为空'
    swaps=$(swapon --show=NAME --noheadings --raw) || usage_error '无法读取交换空间'
    count=$(awk 'NF && $1 !~ /^#/ {n++} END {print n+0}' /etc/fstab) || usage_error '无法读取 fstab'
    if (( count )); then
        if ! entries=$(findmnt --fstab --evaluate -rn -o SOURCE,TARGET); then
            printf '  fstab 解析失败，请用 findmnt --verify 核对。\n'; incomplete=1
            entries=''; config_ok=0
        else
            entry_lines=$(awk 'NF {n++} END {print n+0}' <<< "$entries")
            # -r 会把字段内空白转义，正常每条恰有两个字段；空 SOURCE 或旧式 UUID=... 均为未解析。
            if [[ $entry_lines != "$count" ]] ||
               [[ $entries =~ (^|$'\n')(UUID|PARTUUID|LABEL|PARTLABEL)= ]] ||
               awk 'NF != 2 {bad=1} END {exit (bad ? 0 : 1)}' <<< "$entries"; then
                printf '  fstab 含未解析条目，请用 findmnt --verify 核对。\n'; incomplete=1; config_ok=0
            fi
        fi
    fi
    while IFS=' ' read -r name type mm ro size fs; do
        if (( first )); then
            [[ $name == "$DEVICE" && $type == "$kind" ]] || usage_error '设备已变化'
            first=0
        elif [[ $kind != disk || $type != part ]]; then
            printf '  检测到复杂映射，无法完整判断占用。\n'; incomplete=1; continue
        else
            [[ $(lsblk -dnro PKNAME "$name") == "${disk##*/}" ]] || usage_error '分区归属变化'
        fi
        [[ $name =~ ^/dev/[a-zA-Z0-9._+-]+$ && -b $name && $mm =~ ^[0-9]+:[0-9]+$ && -n $size ]] || usage_error '设备节点异常'
        [[ $(lsblk -dnro MAJ:MIN "$name") == "$mm" ]] || usage_error '设备号发生变化'
        printf '\n%s  %s  %s  %s\n' "$name" "$type" "$size" "${fs:-无文件系统信息}"
        if [[ $ro != 0 ]]; then printf '  只读或状态不明\n'; protect_usage "$name：只读或状态不明"; fi
        checked=0; other_btrfs=0; mounted=0; configured=0; swapping=0
        while IFS=' ' read -r ref target src mounted_fs mid fsroot; do
            raw_src=$src
            src=${src%%\[*}
            # Btrfs 子卷可能使用匿名设备号，需同时核对实际来源。
            if [[ $ref != "$mm" && $src != "$name" && ! $src -ef $name ]]; then
                if [[ $fs == btrfs && $mounted_fs == btrfs ]]; then other_btrfs=1; fi
                continue
            fi
            printf '  已挂载：%s → %s\n' "$name" "$target"
            mounted=1
            # 只有显式规划卸载时才收集。仍逐项检查进程、swap、只读、系统盘和映射。
            if [[ ${3:-} == plan-unmount && $ref == "$mm" && $raw_src == "$name" ]] &&
               direct_mount_row "$mid" "$ref" "$raw_src" "$mounted_fs" "$fsroot"; then
                rebuild_mounts+=("$mid $ref $raw_src $target $mounted_fs $fsroot")
            else
                protect_usage "$name：已挂载至 $target"
            fi
            # 同一文件系统的多个挂载点只查一次；-M 防止挂载点消失后误查父文件系统。
            (( ! checked && tools_ok )) || continue
            printf -v point '%b' "$target"
            if [[ $point != /* || $(findmnt -nro MAJ:MIN -M "$point") != "$ref" ]]; then
                printf '  挂载点状态变化，请重新核对。\n'; incomplete=1; continue
            fi
            if [[ $ref != "$mm" ]]; then
                actual=$(findmnt -nro SOURCE -M "$point") || { incomplete=1; continue; }
                actual=${actual%%\[*}
                [[ $actual == "$name" || $actual -ef $name ]] || { incomplete=1; continue; }
            fi
            usage_processes '使用该文件系统' -m -M "$point"
            checked=1
        done <<< "$mounts"
        if (( other_btrfs && ! checked )); then
            printf '  无法排除多设备 Btrfs 挂载，请核对文件系统成员。\n'; incomplete=1
        elif (( STATUS_ONLY && ! mounted )); then
            printf '  挂载状态：未挂载\n  文件系统占用：未挂载，不适用\n'
        fi
        if (( STATUS_ONLY && mounted && ! checked )); then
            printf '  文件系统占用：无法确认。\n'
        fi
        if [[ $kind == part && ${2:-} == locked-part && $name == "$DEVICE" ]]; then
            usage_processes '直接打开设备' --own-lock "$name"
        else
            usage_processes '直接打开设备' "$name"
        fi
        while IFS= read -r ref; do
            if [[ $ref == "$name" || $ref -ef $name ]]; then
                printf '  正用作交换空间\n'
                swapping=1
                protect_usage "$name：正用作交换空间"
            fi
        done <<< "$swaps"
        if (( STATUS_ONLY && ! swapping )); then printf '  交换空间：未使用\n'; fi
        while IFS=' ' read -r ref dst _; do
            ref=${ref%%\[*}
            if [[ $ref == "$name" || ( $ref == /dev/* && $ref -ef $name ) ]]; then
                printf '  启动配置引用：%s → %s\n' "$name" "$dst"
                configured=1
                # 只有菜单 2/3 显式收集引用。其他保护项始终独立阻止后续操作。
                if [[ ${2:-} == collect ]]; then
                    config_nodes+=("$name")
                    config_dirs+=("${dst%/}")
                else
                    protect_usage "$name：启动配置指向 $dst（配置引用不等于进程占用）"
                fi
                if (( STATUS_ONLY && ! mounted && ! other_btrfs )) && [[ $dst == /* ]]; then
                    report_directory_usage "$dst" "$mounts"
                fi
            fi
        done <<< "$entries"
        if (( STATUS_ONLY )); then
            if (( ! config_ok )); then
                printf '  启动配置：无法确认全部引用。\n'
            elif (( ! configured )); then
                printf '  启动配置：无\n'
            fi
        fi
        holder=$(find "/sys/dev/block/$mm/holders" -mindepth 1 -maxdepth 1 -print -quit) || usage_error "无法检查 $name 上层设备"
        if [[ -n $holder ]]; then
            printf '  上层设备：%s\n' "${holder##*/}"
            protect_usage "$name：存在上层设备 ${holder##*/}"
        elif (( STATUS_ONLY )); then
            printf '  上层设备：无\n'
        fi
    done <<< "$snapshot"
    printf '\n进程列表仅反映当前可见的占用，不能排除其他命名空间或后续变化。\n'
    if (( STATUS_ONLY && busy )); then
        printf '检查结果：已发现 %d 项保护条件\n' "${#reasons[@]}"
        printf '  - %s\n' "${reasons[@]}"
        if (( ! incomplete )); then
            printf 'B2 设备受保护，未做更改。\n' >&2
            exit 1
        fi
    fi
    if (( incomplete )); then usage_error '请核对上述工具、权限或设备信息'; fi
    if (( busy )); then die 'B2 发现挂载、程序占用、配置引用或保护条件，已停止，未清盘'; fi
    if [[ ${3:-} == plan-unmount ]] && (( ${#rebuild_mounts[@]} )); then return 0; fi
    if [[ ${2:-} == collect ]] && (( ${#config_nodes[@]} )); then return 0; fi
    printf '未发现上述占用或引用；这不代表设备没有数据。\n'
}

inspect_selected_device() {
    local kind cmd
    local -a config_nodes=() config_dirs=() rebuild_mounts=()
    for cmd in swapon awk find readlink; do
        command -v "$cmd" >/dev/null || usage_error "缺少 $cmd"
    done
    if (( ! STATUS_ONLY )); then
        printf '%s\n' '警告：整盘操作会导致所有分区数据丢失。输入分区仅检查，不执行清盘。' >&2
    fi
    if [[ -z $DEVICE ]]; then
        [[ -t 0 && -t 2 ]] || die 'B1 非交互检查请用 --device 指定整盘或分区'
        show_disks
        IFS=$' \t' read_prompt -p '请输入整盘或分区的设备名或完整路径（回车取消）：' DEVICE || die 'B4 读取失败，未操作'
        [[ -n $DEVICE ]] || die 'B4 已取消，未操作'
        [[ $DEVICE == */* ]] || DEVICE=/dev/$DEVICE
    fi
    [[ $DEVICE == /dev/* && -b $DEVICE ]] || die 'B2 请选择 lsblk 中的整盘或分区'
    DEVICE=$(readlink -e -- "$DEVICE") || die 'B3 设备路径解析失败，请重新选盘'
    [[ $DEVICE =~ ^/dev/[a-zA-Z0-9._+-]+$ ]] || die 'B2 设备路径异常，请核对 lsblk'
    kind=$(lsblk -dnro TYPE "$DEVICE") || usage_error '无法确定设备类型'
    [[ $kind == disk || $kind == part ]] || die 'B2 只支持直连磁盘或分区，不支持映射设备'
    if (( MENU_ACTIVE && (BLANK || REBUILD) && ! STATUS_ONLY && ! DRY_RUN && ! ASSUME_YES )) &&
       [[ $kind == disk && -t 0 && -t 2 ]]; then
        selected_key=$(disk_identity) || die 'B3 无法确认整盘身份，已停止'
        if (( REBUILD )); then
            inspect_usage disk collect plan-unmount
            if (( ${#rebuild_mounts[@]} )); then
                unmount_for_rebuild
                # 丢弃卸载前的引用快照。若有新挂载，严格拒绝，不能自动追加到清单。
                config_nodes=(); config_dirs=()
                inspect_usage disk collect
                local tree
                read_disk_layout
                verify_rebuild_layout
            fi
        else
            inspect_usage disk collect
        fi
        if (( ${#config_nodes[@]} )); then
            offer_config_removal
            # 移除配置不是清盘授权。刷新后从头执行原有的严格检查，不再次询问移除。
            inspect_usage disk
        fi
        return 0
    fi
    inspect_usage "$kind"
    if (( ! STATUS_ONLY )) && [[ $kind != disk ]]; then
        die 'B2 分区仅检查，不清盘、不重建。仅格式化一个数据分区请用菜单 7。'
    fi
}

# 两条入口共用同一份确认计划。每个设备只能对应一个独立、安全的数据目录。
# config_nodes/config_dirs 来自整盘检查或菜单 6 的选中项，不能根据设备名前缀猜测。
check_removal_plan() {
    local DEVICE TARGET_DIR FS_TYPE entry uuid resolved mm line i point mounts id expected
    local phase=$1
    mounts=$(findmnt -nro TARGET) || die 'B3 无法读取挂载列表，请核对 findmnt'
    [[ -n $mounts ]] || die 'B3 挂载列表为空，请在宿主机核对'
    for i in "${!config_nodes[@]}"; do
        DEVICE=${config_nodes[i]}; TARGET_DIR=${config_dirs[i]}
        maintenance_path "$TARGET_DIR" || die 'B2 拒绝移除系统目录的开机配置'
        if (( MAINTENANCE != 6 )) || [[ $phase == unmounted ]]; then
            while IFS= read -r point; do
                [[ $point != "$TARGET_DIR" && $point != "$TARGET_DIR/"* ]] || die "B2 $point 已挂载，不能移除配置"
            done <<< "$mounts"
        fi
        check_data_device "$DEVICE"
        mm=$(lsblk -dnro MAJ:MIN "$DEVICE") || die "B3 无法读取 $DEVICE 的设备号"
        FS_TYPE=$(blkid -p -s TYPE -o value "$DEVICE") || die "B3 无法识别 $DEVICE 的文件系统"
        case $FS_TYPE in
            ext2|ext3|ext4|xfs|vfat|exfat|ntfs) ;;
            *) die "B2 不自动移除 $DEVICE 的 $FS_TYPE 配置，请人工核对" ;;
        esac
        expected=${removal_ids[i]:-}
        check_config_sources remove
        check_mount_entry "$DEVICE" "${expected##*:}"
        [[ -n $entry ]] || die "B2 未找到 $TARGET_DIR 的唯一普通挂载配置"
        resolved=$(blkid -c /dev/null -t "UUID=$uuid" -o device) || die "B3 无法核对 $DEVICE 的 UUID 归属"
        [[ $resolved != *$'\n'* && $resolved -ef $DEVICE ]] || die "B2 $DEVICE 的 UUID 不唯一或设备不符"
        locate_fstab_line "$TARGET_DIR"
        id=$mm:$FS_TYPE:$uuid
        if [[ $phase == prepare ]]; then
            removal_ids+=("$id")
            removal_edits+=(-e "${line}d")
            details+="  第 $line 行：$DEVICE → $TARGET_DIR（设备号 $mm，$FS_TYPE，UUID=$uuid）"$'\n'
        else
            [[ $id == "${removal_ids[i]}" && ${removal_edits[2*i+1]} == "${line}d" ]] || die 'B4 配置归属已变化，已停止'
        fi
    done
    [[ $(sha256sum < /etc/fstab) == "$original" ]] || die 'B4 开机配置已变化，请重新核对'
}

prepare_removal() {
    local tool
    (( ${#config_nodes[@]} > 0 && ${#config_nodes[@]} == ${#config_dirs[@]} )) || die 'B2 未找到可移除的开机配置'
    for tool in blkid flock sha256sum sed mktemp cp rm mv sync; do
        command -v "$tool" >/dev/null || die "B1 缺少 $tool，不能自动移除配置"
    done
    original=$(sha256sum < /etc/fstab) || die 'B3 无法读取开机配置'
    check_removal_plan prepare
}

recheck_config_disk() {
    local nodes="${config_nodes[*]}" dirs="${config_dirs[*]}"
    local -a config_nodes=() config_dirs=()
    [[ $(disk_identity) == "$selected_key" ]] || die 'B4 整盘身份变化，未清盘'
    inspect_usage disk collect >&2
    [[ ${config_nodes[*]} == "$nodes" && ${config_dirs[*]} == "$dirs" ]] || die 'B4 配置引用已变化，未清盘'
}

# 操作仅在菜单子进程内运行。任何失败都退出本轮，不得回落到清盘或仅卸载。
remove_config_entries() (
    local tmp='' backup='' candidate node busy=0 incomplete=0 tools_ok=1
    lock_fstab
    trap '[[ -z $tmp ]] || rm -f -- "$tmp"' EXIT
    fstab_unchanged || die 'B4 确认期间开机配置已变化，请重新检查'
    if (( MAINTENANCE != 6 )); then recheck_config_disk; fi
    check_removal_plan recheck
    stage_fstab_edit
    LC_ALL=C sed "${removal_edits[@]}" "$backup" >"$tmp" || die 'B5 无法生成候选配置，原配置未替换'
    candidate=$(sha256sum < "$tmp") || die 'B5 无法校验候选配置'
    [[ $candidate != "$original" ]] || die 'B6 候选配置未移除目标条目，已停止'
    findmnt --verify --tab-file "$tmp" >&2 || die 'B6 候选配置验证失败，原配置未替换'
    sync -f "$backup" "$tmp" || die 'B5 无法刷新备份和候选配置，原配置未替换'
    fstab_unchanged && [[ $(sha256sum < "$tmp") == "$candidate" ]] || die 'B4 配置已变化，未替换'
    if (( MAINTENANCE == 6 )); then
        check_removal_plan recheck
        unmount_selected
        log "已卸载：$DEVICE → $TARGET_DIR。正在更新开机配置。"
        trap 'rm -f -- "$tmp"; printf "%s\n" "已卸载，但未确认开机配置更新成功。请核对备份和当前配置，不要重复卸载。" >&2' EXIT
        check_removal_plan unmounted
    else
        probe_disk "$tmp"
        [[ $DISK_KEY == "$selected_key" ]] || die 'B4 整盘身份变化，未替换配置'
        verify_rebuild_layout
        check_removal_plan recheck
        # 验证和刷盘期间可能有新进程打开其他分区；提交前再次核对整盘。
        for node in "${NODES[@]}"; do usage_processes "直接打开 $node" "$node"; done
        (( ! incomplete )) || die 'B3 无法复核设备占用，未替换配置'
        (( ! busy )) || die 'B2 检测到新的程序占用，未替换配置'
        [[ $(disk_identity) == "$selected_key" ]] || die 'B4 整盘已变化，未替换配置'
    fi
    fstab_unchanged && [[ $(sha256sum < "$tmp") == "$candidate" ]] || die 'B4 配置已变化，未覆盖，请用菜单 4 核对'
    mv -fT -- "$tmp" /etc/fstab || die 'B5 替换 fstab 失败，请核对挂载状态和备份，勿直接重试'
    trap - EXIT
    sync -f /etc/fstab || die 'B5 fstab 已保存，但磁盘刷新失败，请核对配置，勿直接重试'
    [[ $(sha256sum < /etc/fstab) == "$candidate" ]] || die 'B6 提交后开机配置发生变化，请人工核对'
    reload_fstab
    log "已移除 ${#config_nodes[@]} 条开机挂载配置。"
)

offer_config_removal() {
    local answer original details=''
    local -a removal_ids=() removal_edits=()
    prepare_removal
    printf '\n检测到残留的开机挂载配置：%s 已卸载，仍有 %d 条配置引用。\n' "$DEVICE" "${#config_nodes[@]}" >&2
    printf '%s\n' '1) 自动备份并移除以上开机挂载配置' '2) 查看相关配置详情' '0) 取消操作' \
        '只备份配置，不备份盘上数据。清盘另需确认，取消清盘不会恢复已移除的配置。' >&2
    while true; do
        IFS=$' \t' read_prompt -p '请选择 [1/2/0]（回车取消）：' answer || die 'B4 未收到选择，未清盘'
        case $answer in
            1) break ;;
            2) printf '配置详情（/etc/fstab）：\n%s' "$details" >&2 ;;
            0|'') log '已取消，未修改开机配置，未清盘。'; exit 0 ;;
            *) printf '请输入 1、2 或 0。\n' >&2 ;;
        esac
    done
    remove_config_entries
    log '尚未清盘，正在重新检查整盘和所有分区。'
}

# 菜单 5：同一进程持有 pidfd 直至操作结束，避免按已复用的数字 PID 发信号。
# 脚本从 fd 3 传递，将标准输入留给终端，使 Python 的 input() 能使用 Readline。
request_process_exit() {
    command -v python3 >/dev/null || die 'B1 菜单 5 需要 Python 3.9 或更新版本'
    python3 -I -B -S /dev/fd/3 "$TARGET_DIR" "$mount_id" "$mount_mm" 3<<'PID_HELPER'
import os, select, signal, subprocess, sys, time

def ask(prompt):
    if os.environ.get('TERM', 'dumb') == 'dumb':
        print(prompt, flush=True)
        prompt = '> '
    try:
        return input(prompt).strip()
    except EOFError:
        return ''

def check_mount(path, mid, mm):
    with open('/proc/self/mountinfo', encoding='utf8', errors='surrogateescape') as stream:
        rows = [line.split() for line in stream]
    matches = [r for r in rows if r[2] == mm or r[4] == path or r[4].startswith(path + '/')]
    if len(matches) != 1 or matches[0][0] != mid or matches[0][2:5] != [mm, '/', path] or os.path.realpath(path) != path:
        raise ValueError('挂载点或设备发生变化，请重新选择')

def occupants(path):
    result = subprocess.run(['fuser', '-m', '-M', path], capture_output=True, timeout=12)
    if result.returncode == 1 and not (result.stdout.strip() or result.stderr.strip()):
        return set()
    ids = result.stdout.split()
    if result.returncode or not ids or not all(s.isdigit() and int(s) > 0 for s in ids):
        raise ValueError('无法可靠查询占用，请用菜单 4 核对')
    return {int(s) for s in ids}

def proc_fields(pid):
    with open(f'/proc/{pid}/stat', 'rb') as f:
        return f.read().rsplit(b') ', 1)[1].split()

def protected_ids():
    protected = {0, 1}
    pid = os.getpid()
    while pid not in protected:
        protected.add(pid)
        pid = int(proc_fields(pid)[1])
    return protected

def identity(pid):
    with open(f'/proc/{pid}/status', 'rb') as f:
        status = dict(line.split(b':', 1) for line in f if b':' in line)
    uids = list(map(int, status[b'Uid'].split()))
    uid = uids[0] if len(uids) == 4 and len(set(uids)) == 1 and int(status[b'CapEff'], 16) == 0 else None
    name = status[b'Name'].strip().decode('utf8', 'replace')
    exe = os.stat(f'/proc/{pid}/exe')
    return uid, name, int(proc_fields(pid)[19]), (exe.st_dev, exe.st_ino)

def alive(fd):
    poll = select.poll()
    poll.register(fd, select.POLLIN)
    return not poll.poll(0)

def wait_for_exit(selected):
    deadline = time.monotonic() + 5
    while any(alive(fd) for fd in selected.values()) and time.monotonic() < deadline:
        time.sleep(0.1)
    pending = []
    for pid, fd in selected.items():
        if alive(fd):
            pending.append(pid)
            print(f'  {pid}：仍在运行，未强制结束')
        else:
            print(f'  {pid}：已退出')
    if pending:
        raise SystemExit('B2 仍有程序未退出。请等待或联系服务管理员。')

def stop_selected(path, mid, mm):
    check_mount(path, mid, mm)
    protected = protected_ids()
    handles, records = {}, {}
    try:
        print('PID    用户ID    程序名（仅可选择标明“可选”的进程）')
        for pid in sorted(occupants(path)):
            if pid in protected:
                print(f'{pid}    系统或当前会话，已保护')
                continue
            try:
                fd = os.pidfd_open(pid)
                handles[pid] = fd
                info = identity(pid)
            except OSError:
                print(f'{pid}    已退出或无法核验，已跳过')
                continue
            uid, name = info[:2]
            if uid and alive(fd) and name not in {'sshd', 'sshd-session', 'systemd', 'dbus-daemon', 'mysqld', 'mariadbd', 'postgres', 'mongod', 'redis-server'}:
                records[pid] = info
            user = uid if uid is not None else '特权'
            print(f'{pid}    {user}    {ascii(name)}    ' + ('可选' if pid in records else '受保护'))
        if not records:
            print('没有可选进程。root、特权进程及部分关键服务受保护，请由管理员处理。')
            return
        text = ask('输入一个或多个 PID，用空格或逗号分隔（回车取消）：')
        if not text:
            print('已取消。'); return
        fields = text.replace(',', ' ').replace('，', ' ').split()
        if not 1 <= len(fields) <= 16 or not all(s.isascii() and s.isdigit() and len(s) <= 10 for s in fields):
            raise ValueError('请输入 1 至 16 个列表中的可选 PID')
        pids = [int(s) for s in fields]
        if len(set(pids)) != len(pids) or not set(pids) <= records.keys():
            raise ValueError('包含重复、未列出或受保护的 PID，本批已取消')
        print(f'目标：{path}。请求退出会影响整个进程，可能中断其他业务或丢失未保存的内容。')
        for pid in pids:
            print(f'  {pid}  {ascii(records[pid][1])}')
        if ask('确认请输入 STOP（其他输入取消）：') != 'STOP':
            print('已取消。'); return
        check_mount(path, mid, mm)
        current = occupants(path)
        check_mount(path, mid, mm)
        for pid in pids:
            try:
                unchanged = pid in current and alive(handles[pid]) and identity(pid) == records[pid]
            except OSError:
                unchanged = False
            if not unchanged:
                raise ValueError('进程身份或占用已变化，本批已取消')
        for pid in pids:
            signal.pidfd_send_signal(handles[pid], signal.SIGTERM)
            print(f'  {pid}：已请求正常退出', flush=True)
        wait_for_exit({pid: handles[pid] for pid in pids})
        print('请用菜单 4 复查占用。服务可能自动重启，未自动卸载。')
    finally:
        for fd in handles.values():
            os.close(fd)

if __name__ == '__main__':
    if not hasattr(os, 'pidfd_open') or not hasattr(signal, 'pidfd_send_signal'):
        raise SystemExit('B1 需要 Python 3.9+ 和 Linux pidfd 支持，不使用不安全的回退。')
    if not sys.stdin.isatty() or not sys.stdout.isatty():
        raise SystemExit('B1 仅允许交互终端操作。')
    try:
        import readline  # -S 不自动加载；导入后 input() 可编辑 PID 和 STOP。
    except ImportError:
        print('提示：Python 缺少 readline，使用终端默认编辑；可按 Ctrl+U 清空重输。', flush=True)
    try:
        stop_selected(*sys.argv[1:])
    except ValueError as exc:
        raise SystemExit(f'B4 {exc}')
    except (OSError, KeyError, IndexError, subprocess.TimeoutExpired, KeyboardInterrupt) as exc:
        raise SystemExit(f'B3 操作中断（{type(exc).__name__}），可能已部分发送请求，请用菜单 4 复查。')
PID_HELPER
}

# 维护菜单只处理独立、本地、直接挂载的数据文件系统，不从目录推测父挂载点。
maintenance_table() {
    findmnt -rn -o ID,MAJ:MIN,SOURCE,TARGET,FSTYPE,FSROOT
}

# 菜单 3、5、6 只接受真实设备直接挂载的文件系统根目录。
direct_mount_row() {
    [[ $1 =~ ^[0-9]+$ && $2 =~ ^[0-9]+:[0-9]+$ && $3 =~ ^/dev/[a-zA-Z0-9._+-]+$ &&
       $5 == / && $4 =~ ^(ext[234]|xfs|vfat|exfat|ntfs3)$ ]]
}

maintenance_path() {
    local TARGET_DIR=$1
    case $TARGET_DIR in
        /|/usr|/usr/*|/bin|/bin/*|/sbin|/sbin/*|/lib*|/var|/var/*|/root|/root/*|/home|/home/*|/tmp|/tmp/*|/opt|/opt/*|/snap|/snap/*|/lost+found) return 1 ;;
    esac
    check_target_path
}

verify_maintenance_mount() {
    local table row id mm src path fs sub matches=0
    maintenance_path "$TARGET_DIR" || die 'B2 拒绝维护系统目录'
    check_data_device "$DEVICE"
    [[ $(lsblk -dnro MAJ:MIN "$DEVICE") == "$mount_mm" ]] || die 'B4 设备号变化，请重新选择'
    table=$(maintenance_table) || die 'B3 无法复核挂载表，请检查 findmnt'
    while IFS= read -r row; do
        IFS=' ' read -r id mm src path fs sub <<< "$row"
        if [[ $row == "$selected_row" ]]; then
            matches=$((matches+1))
        elif [[ $mm == "$mount_mm" || $path == "$TARGET_DIR" || $path == "$TARGET_DIR/"* ]]; then
            die 'B2 设备有多个挂载点、子挂载或挂载已变化，请用菜单 4 核对'
        fi
    done <<< "$table"
    (( matches == 1 )) || die 'B4 原挂载已变化，未执行操作'
    [[ $(findmnt -nro MAJ:MIN -M "$TARGET_DIR") == "$mount_mm" ]] || die 'B4 挂载点与设备不一致'
}

require_idle_mount() {
    local busy=0 incomplete=0 tools_ok=1
    usage_processes '使用该文件系统' -m -M "$TARGET_DIR"
    usage_processes '直接打开设备' "$DEVICE"
    (( ! incomplete )) || die 'B3 占用检查不完整，未卸载，请用菜单 4 核对'
    (( ! busy )) || die 'B2 仍有程序占用，未卸载。请先退出相关程序，或用菜单 5 查看可选进程'
}

maintain_mount() {
    local table row id mm src path fs sub cmd number answer selected_row mount_id mount_mm
    local DEVICE TARGET_DIR action original details=''
    local -a choices=() config_nodes=() config_dirs=() removal_ids=() removal_edits=()
    [[ -t 0 && -t 2 ]] || die 'B1 维护只允许在交互终端执行'
    for cmd in awk find readlink fuser; do
        command -v "$cmd" >/dev/null || die "B1 缺少 $cmd（fuser 来自 psmisc），未操作"
    done
    table=$(maintenance_table) || die 'B3 无法列出挂载点，请检查 findmnt 版本'
    printf '%s\n' '请选择数据挂载点（不显示系统盘和不支持的挂载）：' >&2
    while IFS= read -r row; do
        IFS=' ' read -r id mm src path fs sub <<< "$row"
        direct_mount_row "$id" "$mm" "$src" "$fs" "$sub" || continue
        ( maintenance_path "$path" && check_data_device "$src" ) >/dev/null 2>&1 || continue
        choices+=("$row")
        printf '  %s) %s  →  %s  (%s)\n' "${#choices[@]}" "$src" "$path" "$fs" >&2
    done <<< "$table"
    (( ${#choices[@]} )) || die 'B2 没有可维护的独立数据挂载点，请用菜单 4 核对设备'
    IFS=$' \t' read_prompt -p '输入挂载点编号（回车取消）：' number || die 'B4 未收到编号，未操作'
    if [[ -z $number || $number == 0 ]]; then log '已取消。'; return 0; fi
    if [[ ! $number =~ ^[1-9][0-9]{0,3}$ ]] || (( number > ${#choices[@]} )); then
        die 'B1 编号不在列表中，未操作'
    fi
    selected_row=${choices[number - 1]}
    IFS=' ' read -r mount_id mount_mm DEVICE TARGET_DIR fs sub <<< "$selected_row"
    verify_maintenance_mount
    printf '已选：%s → %s（%s）\n' "$DEVICE" "$TARGET_DIR" "$fs" >&2
    if (( MAINTENANCE == 5 )); then
        request_process_exit >&2
        return $?
    fi
    (( MAINTENANCE == 6 )) || die 'B1 未知维护操作，已停止'
    for cmd in umount timeout ps; do
        command -v "$cmd" >/dev/null || die "B1 缺少 $cmd，未卸载"
    done
    require_idle_mount
    printf '卸载后 %s 将不再显示该盘文件。请确保服务已停写，以免新数据写到系统盘。\n' "$TARGET_DIR" >&2
    printf '%s\n' '1) 仅卸载（保留开机自动挂载配置）' \
        '2) 卸载并取消开机自动挂载（自动备份配置）' '0) 取消操作' >&2
    while true; do
        IFS=$' \t' read_prompt -p '请选择 [1/2/0]（回车取消）：' action || die 'B4 未收到选择，未卸载'
        case $action in
            1) printf '只卸载 %s，不修改开机配置。\n' "$TARGET_DIR" >&2; break ;;
            2)
                config_nodes=("$DEVICE"); config_dirs=("$TARGET_DIR")
                prepare_removal
                printf '将先备份配置，验证卸载成功后移除以下条目：\n%s' "$details" >&2
                break ;;
            0|'') log '已取消，未卸载。'; return 0 ;;
            *) printf '请输入 1、2 或 0。\n' >&2 ;;
        esac
    done
    IFS=$' \t' read_prompt -p '确认请输入 UNMOUNT（其他输入取消）：' answer || die 'B4 未收到确认，未卸载'
    if [[ $answer != UNMOUNT ]]; then log '已取消。'; return 0; fi
    if [[ $action == 2 ]]; then
        remove_config_entries
    else
        unmount_selected
        log "已卸载：$DEVICE → $TARGET_DIR。开机配置未修改，重启后可能再次挂载。"
    fi
}

unmount_selected() {
    local table id mm src path fs sub
    verify_maintenance_mount
    require_idle_mount
    verify_maintenance_mount
    umount -i -- "$TARGET_DIR" || die 'B5 正常卸载失败，请用菜单 4 复查，不会强制卸载'
    table=$(maintenance_table) || die 'B6 卸载命令已执行，但无法验证，请检查 findmnt'
    [[ -n $table ]] || die 'B6 挂载表为空，无法确认卸载结果'
    while IFS=' ' read -r id mm src path fs sub; do
        [[ $id != "$mount_id" && $path != "$TARGET_DIR" && $path != "$TARGET_DIR/"* && $mm != "$mount_mm" ]] ||
            die 'B6 检测到挂载仍存在或被重新挂载，请核对 findmnt，不要重复卸载'
    done <<< "$table"
}

# 局部绑定菜单 6 的单个挂载上下文，不能把后续清盘设备改成分区。
rebuild_mount_step() {
    local selected_row=$1 whole=$DEVICE mount_id mount_mm DEVICE TARGET_DIR fs sub
    IFS=' ' read -r mount_id mount_mm DEVICE TARGET_DIR fs sub <<< "$selected_row"
    if [[ $DEVICE != "$whole" ]]; then
        [[ /dev/$(lsblk -dnro PKNAME "$DEVICE") == "$whole" ]] || die 'B4 分区已不属于所选整盘，停止卸载'
    fi
    if [[ $2 == check ]]; then
        verify_maintenance_mount
        printf '  %s → %s（%s）\n' "$DEVICE" "$TARGET_DIR" "$fs" >&2
    elif [[ $2 == unmount ]]; then
        unmount_selected
        log "已卸载：$DEVICE → $TARGET_DIR（尚未清盘）。"
    else
        die 'B1 未知卸载步骤，已停止'
    fi
}

# 仅对本轮已经规划卸载的整盘生效；清盘开始后不能再拿旧签名验收新盘。
verify_rebuild_layout() {
    [[ -z ${rebuild_state:-} || $STATE == "$rebuild_state" ]] ||
        die 'B4 磁盘身份、结构或签名已变化，停止重建，未清盘。请用菜单 4 核对'
}

# 确认后、每一项卸载前，重查整盘及所有分区。只允许已确认清单的剩余部分。
recheck_rebuild_mounts() {
    local expected=$1 tree
    local -a rebuild_mounts=() config_nodes=() config_dirs=()
    [[ $(disk_identity) == "$selected_key" ]] || die 'B4 整盘身份变化，停止卸载，未清盘'
    inspect_usage disk collect plan-unmount >/dev/null
    [[ ${rebuild_mounts[*]} == "$expected" ]] || die 'B4 挂载清单发生变化，已停止，请用菜单 4 核对'
    read_disk_layout
    verify_rebuild_layout
}

unmount_for_rebuild() {
    local answer row i tree cmd
    for cmd in umount wipefs; do
        command -v "$cmd" >/dev/null || die "B1 缺少 $cmd，未卸载"
    done
    read_disk_layout
    [[ $DISK_KEY == "$selected_key" ]] || die 'B4 整盘身份变化，未卸载'
    rebuild_state=$STATE
    printf '\n重建 %s 前，需正常卸载以下 %d 个数据挂载点：\n' "$DEVICE" "${#rebuild_mounts[@]}" >&2
    for row in "${rebuild_mounts[@]}"; do rebuild_mount_step "$row" check; done
    printf '%s\n' '请先停止服务写入，避免卸载后数据写到系统盘。不会强制卸载或停止进程。' \
        '本次只确认卸载，开机配置和清盘另行确认。后续取消不会自动恢复已卸载的目录。' >&2
    IFS=$' \t' read_prompt -p '确认请输入 UNMOUNT（其他输入取消）：' answer || die 'B4 未收到确认，未卸载、未清盘'
    if [[ $answer != UNMOUNT ]]; then log '已取消重建，未卸载、未清盘。'; exit 0; fi
    # 避免明知重建工具不可用还先卸载；真正清盘前仍会重新检查。
    check_write_tools
    for i in "${!rebuild_mounts[@]}"; do
        recheck_rebuild_mounts "${rebuild_mounts[*]:i}"
        rebuild_mount_step "${rebuild_mounts[i]}" unmount
    done
    log '卸载验收通过，正在重新检查整盘和开机配置。'
}

blank_disk() {
    local answer before key node remaining
    command -v wipefs >/dev/null || die 'B1 缺少 wipefs，未操作'
    key=$(disk_identity) || die 'B3 无法读取磁盘身份，请检查 lsblk'
    [[ -z ${selected_key:-} || $key == "$selected_key" ]] || die 'B4 与检查时的整盘身份不符，未清盘'
    lsblk -po NAME,SIZE,TYPE,FSTYPE,UUID,MOUNTPOINT,MODEL,SERIAL "$DEVICE" >&2 ||
        die 'B3 无法显示设备信息，已停止，请检查 lsblk'
    probe_disk
    [[ $key == "$DISK_KEY" ]] || die 'B4 磁盘身份变化，请重新选盘'
    verify_rebuild_layout
    before=$STATE
    if (( ! HAS_SIGNATURE )); then
        verify_blank
        if (( ! REBUILD )); then
            log "$DEVICE 已是空白裸盘，无需写入"
            return 0
        fi
        log "$DEVICE 已是空白裸盘，跳过清除，仍须确认重新分区。"
    fi

    check_write_tools
    # 从已核对的数组取子分区，整盘排在最后，兼容 NVMe。
    local -a order=("${NODES[@]:1}" "$DEVICE")
    if (( HAS_SIGNATURE )); then
        printf '清除顺序：%s\n' "${order[@]}" >&2
    fi
    printf '警告：%s 的原数据将丢失。无数据备份，不是安全覆零。\n' "$DEVICE" >&2
    if (( REBUILD )); then
        plan_rebuild
    fi
    if (( DRY_RUN )); then
        if (( ! REBUILD )); then
            log '预览：仅清除签名及分区表，再刷新并验收；未写入、不挂载、不修改 fstab。'
        fi
        return 0
    fi
    read_prompt -p "确认请输入 ERASE $DEVICE（其他输入取消）：" answer || die 'B4 未收到确认，未清盘'
    [[ $answer == "ERASE $DEVICE" ]] || die 'B4 确认不匹配，未清盘'

    if (( REBUILD )); then
        check_destination
        mkdir -p -- "$TARGET_DIR" || die 'B2 无法创建挂载目录，未清盘，请检查权限'
        check_destination
        if (( ! HAS_SIGNATURE )); then return 0; fi
    fi
    lock_disk
    probe_disk
    [[ $before == "$STATE" ]] || die 'B4 设备或签名已变化，未清盘，请重新预览'
    for node in "${order[@]}"; do
        [[ $(disk_identity) == "$key" ]] || die 'B5 无法确认原磁盘身份，可能已部分清除，请检查 lsblk'
        require_idle_disk "清除 $node 前（此前步骤可能已经写入）"
        LOCK_BLOCK_DEVICE=0 wipefs -a "$node" || die "B5 清除 $node 失败（$?），可能已部分清除，请用 lsblk -f 和 wipefs 核查"
        remaining=$(wipefs --no-act --noheadings --output TYPE "$node") ||
            die "B6 无法复核 $node，可能已部分清除，请人工核查"
        [[ -z $remaining ]] || die "B6 $node 仍有签名，已停止，请检查 wipefs $node"
    done
    # wipefs 清除分区表时已通知内核；刷新后仍须验收裸盘。
    unlock_and_refresh 清盘 "$key"
    probe_disk
    [[ $key == "$DISK_KEY" ]] || die 'B6 设备发生变化，无法验收，请核对物理磁盘'
    verify_blank
    if (( REBUILD )); then
        printf '裸盘验收通过，接下来重新分区并挂载。\n' >&2
    else
        log "$DEVICE 已恢复为空白裸盘：无分区表、无分区、无文件系统签名、未挂载。"
    fi
}

# 菜单 7 只读核对内核中的分区与盘上分区表。不能从设备名末尾的数字推测父盘。
# layout、bytes、part_id 由 format_partition 局部持有，格式化后也必须保持不变。
partition_layout() {
    local stage=$1 key fields mm type start table first sectors kind ident matches=0 end
    [[ $(lsblk -dnro TYPE "$DEVICE") == part && /dev/$(lsblk -dnro PKNAME "$DEVICE") == "$parent" &&
       $(lsblk -dnro TYPE "$parent") == disk ]] || die "B${stage} 分区归属变化，请用 lsblk -f 核对"
    key=$(disk_identity "$parent") || die "B${stage} 无法确认父盘身份"
    fields=$(lsblk -bdnro MAJ:MIN,SIZE,PARTTYPE,PARTUUID "$DEVICE") || die "B${stage} 无法读取分区信息"
    start=$(lsblk -dnro START "$DEVICE") || die "B${stage} 无法读取分区起点"
    table=$(partx -g -r -o START,SECTORS,TYPE,UUID "$parent") || die "B${stage} 无法只读核对父盘分区表"
    layout=$key$'\n'$fields$'\n'$start$'\n'$table
    if [[ -n $planned_layout ]]; then
        [[ $layout == "$planned_layout" ]] || die "B${stage} 磁盘身份或分区表发生变化，请用 lsblk -f 核对"
        return 0
    fi
    IFS=' ' read -r mm bytes type part_id <<< "$fields"
    [[ $fields != *$'\n'* && $mm =~ ^[0-9]+:[0-9]+$ && $start =~ ^[1-9][0-9]{0,16}$ &&
       $bytes =~ ^[1-9][0-9]{0,18}$ && $part_id =~ ^[a-fA-F0-9-]+$ && -n $table ]] ||
        die 'B3 分区起点、容量或 PARTUUID 不明确，拒绝格式化'
    case ${type,,} in
        0fc63daf-8483-4772-8e79-3d69d8477de4|0x83) ;;
        *) die 'B2 仅支持 GPT/MBR 的普通 Linux 数据分区，拒绝启动、扩展和其他特殊分区' ;;
    esac
    # START 和 partx 的 SECTORS 均按 512 字节扇区计。目标必须唯一且不与其他范围相交。
    (( bytes > 0 && bytes % 512 == 0 )) || die 'B3 分区容量异常'
    end=$((start + bytes / 512))
    while IFS=' ' read -r first sectors kind ident; do
        [[ $first =~ ^[1-9][0-9]{0,16}$ && $sectors =~ ^[1-9][0-9]{0,16}$ ]] || die 'B3 无法确认分区范围'
        if [[ $first == "$start" ]]; then
            [[ $sectors == "$((bytes / 512))" && ${kind,,} == "${type,,}" && ${ident,,} == "${part_id,,}" ]] ||
                die 'B4 分区节点与盘上分区表不符，未格式化'
            matches=$((matches + 1))
        elif (( first < end && first + sectors > start )) || [[ ${ident,,} == "${part_id,,}" ]]; then
            die 'B2 存在重叠分区或重复 PARTUUID，拒绝格式化'
        fi
    done <<< "$table"
    (( matches == 1 )) || die 'B2 无法唯一定位分区，未格式化'
}

# 只检查父盘本身是否被直接打开，不要求其他独立分区卸载。
check_partition_parent() {
    local DEVICE=$parent busy=0 incomplete=0 tools_ok=1 mounts swaps mm ref src
    check_data_device "$DEVICE"
    mm=$(lsblk -dnro MAJ:MIN "$DEVICE") || die 'B3 无法确认父盘设备号'
    mounts=$(findmnt -rn -o MAJ:MIN,TARGET,SOURCE,FSTYPE) || die 'B3 无法确认父盘挂载情况'
    [[ -n $mounts && $mm =~ ^[0-9]+:[0-9]+$ ]] || die 'B3 无法确定父盘状态'
    while IFS=' ' read -r ref _ src _; do
        [[ $ref != "$mm" && ! ${src%%\[*} -ef $DEVICE ]] || die 'B2 父盘本身已挂载，拒绝格式化'
    done <<< "$mounts"
    swaps=$(swapon --show=NAME --noheadings --raw) || die 'B3 无法核对父盘交换空间'
    while IFS= read -r ref; do
        [[ ! $ref -ef $DEVICE ]] || die 'B2 父盘本身正用作交换空间，拒绝格式化'
    done <<< "$swaps"
    if [[ $1 == locked ]]; then
        usage_processes '直接打开父盘' --own-lock "$DEVICE"
    else
        usage_processes '直接打开父盘' "$DEVICE"
    fi
    (( ! incomplete )) || die 'B3 父盘占用检查不完整，未格式化'
    (( ! busy )) || die 'B2 父盘正被程序直接使用，未格式化'
}

check_partition_signatures() {
    local sig offset
    sig=$(wipefs --no-act --noheadings --output TYPE,OFFSET,UUID "$DEVICE") || die 'B3 无法检查分区签名'
    if [[ $1 == locked ]]; then
        [[ $sig == "$old_signature" ]] || die 'B4 确认期间分区签名变化，未格式化'
        return 0
    fi
    old_signature=$sig
    [[ -n $sig ]] || return 0
    IFS=' ' read -r old_type offset old_uuid <<< "$sig"
    [[ $sig != *$'\n'* && $old_type =~ ^(ext[234]|xfs|vfat|exfat|ntfs)$ &&
       -n $offset && $old_uuid =~ ^[a-fA-F0-9-]+$ ]] ||
        die 'B2 发现复杂、多重或不支持的分区签名，拒绝格式化，请人工核对 wipefs'
}

format_partition() {
    local DEVICE='' parent name choice answer cmd bytes part_id layout planned_layout='' part_key
    local old_signature old_type='' old_uuid='' new_uuid force
    (( MENU_ACTIVE && MAINTENANCE == 7 && ! DRY_RUN && ! ASSUME_YES && ! FORMAT && ! BLANK && ! REBUILD && ! STATUS_ONLY )) &&
        [[ -t 0 && -t 2 ]] || die 'B1 仅允许在交互菜单 7 格式化单个分区'
    for cmd in blkid partx wipefs swapon find readlink awk; do
        command -v "$cmd" >/dev/null || die "B1 缺少 $cmd，未格式化"
    done
    printf '%s\n' '仅格式化一个已有数据分区。请先备份该分区的文件。' \
        '已挂载或有开机配置引用时，请用菜单 4 核对；菜单 6 可正常卸载。' >&2
    show_disks
    IFS=$' \t' read_prompt -p '输入分区名或完整路径，如 vdb1 或 /dev/vdb1（回车取消）：' name || die 'B4 未收到分区，未格式化'
    if [[ -z $name || $name == 0 ]]; then log '已取消，未格式化。'; return 0; fi
    DEVICE=/dev/${name#/dev/}
    [[ $DEVICE =~ ^/dev/[a-zA-Z0-9._+-]+$ && -b $DEVICE && $(readlink -e -- "$DEVICE") == "$DEVICE" &&
       $(lsblk -dnro TYPE "$DEVICE") == part ]] || die 'B2 只接受已有分区（如 /dev/vdb1），不能选择整盘、别名或映射设备'
    parent=$(lsblk -dnro PKNAME "$DEVICE") || die 'B3 无法确定分区父盘'
    [[ $parent =~ ^[a-zA-Z0-9._+-]+$ ]] || die 'B2 分区归属不明确'
    parent=/dev/$parent
    inspect_usage part
    check_partition_parent initial
    partition_layout 3
    planned_layout=$layout
    check_partition_signatures initial
    printf '\n目标分区：%s（%s 字节）\n所属整盘：%s\n原文件系统：%s，UUID=%s\nPARTUUID=%s\n' \
        "$DEVICE" "$bytes" "$parent" "${old_type:-未发现签名}" "${old_uuid:-无}" "$part_id" >&2
    printf '%s\n' '目标文件系统：1) ext4（默认）  2) XFS  3) Btrfs  0) 取消' >&2
    while true; do
        IFS=$' \t' read_prompt -p '请选择 [1/2/3/0]：' choice || die 'B4 未收到选择，未格式化'
        case $choice in
            ''|1) FS_TYPE=ext4; force=-F; break ;;
            2) FS_TYPE=xfs; force=-f; break ;;
            3) FS_TYPE=btrfs; force=-f; break ;;
            0) log '已取消，未格式化。'; return 0 ;;
            *) printf '请输入 1、2、3 或 0。\n' >&2 ;;
        esac
    done
    check_fs_capacity "$bytes"
    check_write_tools
    command -v "mkfs.$FS_TYPE" >/dev/null || die "B1 缺少 mkfs.$FS_TYPE，未格式化"
    printf '警告：将把 %s 格式化为 %s，该分区全部原数据将丢失！\n' "$DEVICE" "$FS_TYPE" >&2
    printf '%s\n' '不重建分区表，不修改开机配置，不自动挂载。' >&2
    IFS= read_prompt -p "确认请输入 FORMAT $DEVICE（其他输入取消）：" answer || die 'B4 未收到确认，未格式化'
    if [[ $answer != "FORMAT $DEVICE" ]]; then log '已取消，未格式化。'; return 0; fi

    # 父盘锁与菜单 2/3 互斥。分区另持 fd 9；只有这两个自身描述符可从占用中排除。
    exec 8<"$parent" || die 'B3 无法打开父盘，未格式化'
    flock -w 3 8 || die 'B2 父盘已锁定，未格式化'
    lock_disk
    [[ /proc/$BASHPID/fd/8 -ef $parent && /proc/$BASHPID/fd/9 -ef $DEVICE ]] || die 'B4 无法确认原分区和父盘锁，未格式化'
    partition_layout 4
    check_partition_parent locked
    inspect_usage part locked-part
    check_partition_signatures locked
    part_key=$(disk_identity) || die 'B3 无法确认分区身份，未格式化'
    partition_layout 4
    [[ /proc/$BASHPID/fd/8 -ef $parent && /proc/$BASHPID/fd/9 -ef $DEVICE ]] || die 'B4 设备节点变化，未格式化'
    # 不清除签名或重建分区表；始终只给 mkfs 一个分区。
    "mkfs.$FS_TYPE" "$force" "$DEVICE" </dev/null || die "B5 $DEVICE 格式化失败，可能已部分写入，请检查 lsblk -f，勿直接重试"
    exec 8<&-
    unlock_and_refresh 分区格式化 "$part_key"
    partition_layout 6
    new_uuid=$(blkid -p -s UUID -o value "$DEVICE") || die 'B6 格式化已执行，无法核对新 UUID，请检查 lsblk -f，勿重试'
    [[ $new_uuid =~ ^[a-fA-F0-9-]+$ && ${new_uuid,,} != "${old_uuid,,}" &&
       $(blkid -p -s TYPE -o value "$DEVICE") == "$FS_TYPE" ]] || die 'B6 格式化已执行，文件系统类型或新 UUID 验收失败，勿直接重试'
    if findmnt -rn -S "$DEVICE" >/dev/null; then
        die "B6 格式化已完成，但发现 $DEVICE 被挂载，请用菜单 4 核对，勿重复格式化"
    elif (( $? != 1 )); then
        die 'B6 格式化已执行，无法确认挂载状态，请核对 findmnt，勿重复格式化'
    fi
    log "分区格式化成功：$DEVICE（$FS_TYPE，UUID=$new_uuid）。未挂载；需要挂载请选菜单 1。"
}

run_action() {
    local selected_key='' rebuild_state=''
    validate_action
    if (( MAINTENANCE == 7 )); then
        format_partition
        exit $?
    fi
    if (( MAINTENANCE )); then
        maintain_mount
        exit $?
    fi

    if (( STATUS_ONLY )); then
        inspect_selected_device
        exit 0
    fi

    if (( BLANK || REBUILD )); then
        inspect_selected_device
        blank_disk
        if (( REBUILD && ! DRY_RUN )); then
            initialize_disk
            mount_rebuilt
        fi
        exit 0
    fi

    run_mount
}

run_mount() {
    local other_target=''
    for cmd in mount blkid mountpoint awk find readlink flock mktemp cp mv rm sync sha256sum mkdir df; do
        command -v "$cmd" >/dev/null || die "B1 缺少 $cmd，请先安装"
    done
    # 挂载流程：命令行未给出的设备和目录，在终端里交互输入。
    if [[ -t 0 && -t 2 ]]; then
        if [[ -z $DEVICE ]]; then
            log "当前磁盘和分区："
            show_disks
            while true; do
                IFS=$' \t' read_prompt -p "指定设备或分区（如 /dev/vdb 或 vdb，回车取消）：" DEVICE || die 'B4 未收到设备，已取消'
                [[ -n $DEVICE ]] || die 'B4 已取消'
                [[ $DEVICE == /* ]] || DEVICE=/dev/$DEVICE
                [[ $DEVICE == /dev/* && -b $DEVICE ]] && break
                log "不是可用的块设备：$DEVICE，请重新输入"
            done
        fi
        if (( ! TARGET_GIVEN && ! ASSUME_YES )); then
            prompt_target 1
        fi
    fi

    check_target_path
    [[ -n $DEVICE ]] || die 'B1 非交互运行时请用 --device 指定设备或分区'
    [[ -b $DEVICE ]] || die "设备不存在或不是块设备：$DEVICE"
    DEVICE=$(readlink -e -- "$DEVICE") || die 'B3 无法解析设备路径'
    check_data_device "$DEVICE"

    if mountpoint -q -- "$TARGET_DIR"; then
        (( ! FORMAT )) || die 'B2 目标目录已挂载，拒绝初始化'
        mounted_source=$(findmnt -nro SOURCE -M "$TARGET_DIR") || die 'B3 无法读取当前挂载来源'
        current=${mounted_source%%\[*}
        if [[ -n $DEVICE && ! $current -ef $DEVICE ]]; then
            parent=$(lsblk -dnro PKNAME "$current" 2>/dev/null || true)
            [[ -n $parent && /dev/$parent -ef $DEVICE ]] ||
                die "B2 $TARGET_DIR 已挂载 $current，不是指定的 $DEVICE"
        fi
        check_persist "$mounted_source"
        exit 0
    fi
    check_destination 1

    device_type=$(lsblk -dnro TYPE "$DEVICE")
    # 显式 --format 只针对整盘且要求裸盘；不要先替用户挑选已有分区，否则会以误导性的类型错误结束。
    if [[ $device_type == disk && $FORMAT == 0 ]]; then
        snapshot=$(lsblk -nrpo NAME,TYPE,MOUNTPOINT "$DEVICE") || die 'B3 无法读取分区列表，已停止'
        [[ -n $snapshot ]] || die 'B3 磁盘结构为空，已停止'
        all_parts=(); parts=()
        while IFS=' ' read -r name kind point; do
            [[ $kind == part ]] || continue
            all_parts+=("$name")
            if [[ -z $point ]]; then parts+=("$name"); fi
        done <<< "$snapshot"
        if ((${#parts[@]})); then
            if ((${#parts[@]} > 1)); then
                [[ -t 0 && -t 2 ]] || die "磁盘包含多个未挂载分区，请用 --device 明确指定分区：${parts[*]}"
                for i in "${!parts[@]}"; do
                    printf '%s) %s  %s\n' "$((i + 1))" "${parts[i]}" "$(lsblk -dnro SIZE,FSTYPE "${parts[i]}")" >&2
                done
                while true; do
                    IFS=$' \t' read_prompt -p '选择分区编号（0 取消）：' number || die 'B4 未收到编号，已取消'
                    [[ $number != 0 ]] || die 'B4 已取消'
                    [[ $number =~ ^[1-9][0-9]{0,2}$ ]] && (( number <= ${#parts[@]} )) && break
                    log '编号无效，请重新输入'
                done
                DEVICE=${parts[number - 1]}
            else
                DEVICE=${parts[0]}
            fi
            log "使用已有分区：$DEVICE"
        elif ((${#all_parts[@]})); then
            die "整块磁盘已有分区但没有可用的未挂载分区；为避免清空数据，不执行格式化。请用 --device 指定目标分区。"
        elif [[ -z $TARGET_RECORDS ]]; then
            # 无分区的整盘可能直接带文件系统；只有探测不到类型时才初始化。
            rc=0
            fs=$(blkid -p -s TYPE -o value "$DEVICE") || rc=$?
            (( rc == 0 || rc == 2 )) || die "B3 探测 $DEVICE 失败"
            [[ -n $fs ]] || FORMAT=1
        fi
    fi

    if [[ -n $TARGET_RECORDS ]]; then
        mount_configured
        exit 0
    fi

    if (( FORMAT )); then
        # 设备可能已从整盘切换为分区，切换后重新读取类型。
        check_fstab_write
        device_type=$(lsblk -dnro TYPE "$DEVICE")
        [[ $device_type == disk ]] || die "--format 只允许作用于整块磁盘：$DEVICE"
        [[ $FS_TYPE =~ ^(ext4|xfs|btrfs)$ ]] || die "不支持的文件系统类型：$FS_TYPE（可选 ext4、xfs、btrfs）"
        # 初始化不得隐式清盘，--yes 也不能跳过磁盘确认。
        for cmd in wipefs swapon; do
            command -v "$cmd" >/dev/null || die "B1 缺少 $cmd，请先安装相应工具"
        done
        probe_disk
        verify_blank
        check_write_tools
        command -v "mkfs.$FS_TYPE" >/dev/null || die "B1 缺少 mkfs.$FS_TYPE，请先安装相应工具"
        if (( DRY_RUN )); then
            log "预览：$DEVICE 新建 GPT 分区，格式化为 $FS_TYPE 并挂载至 $TARGET_DIR；未写入"
            exit 0
        fi
        [[ -t 0 && -t 2 ]] || die 'B1 初始化需交互终端，预览请加 --dry-run'
    else
        if (( MENU_ACTIVE && ! DRY_RUN && ! ASSUME_YES )) && [[ -t 0 && -t 2 ]]; then
            check_existing discover
            if [[ -n $other_target ]]; then
                mount_configured "$other_target"
                return 0
            fi
        else
            check_existing
        fi
        check_fstab_write
        planned_uuid=$(blkid -p -s UUID -o value "$DEVICE") || die "B3 无法读取 $DEVICE 的 UUID"
        [[ $planned_uuid =~ ^[a-fA-F0-9-]+$ ]] || die 'B3 文件系统 UUID 异常'
    fi

    log "计划：$DEVICE（$FS_TYPE）-> $TARGET_DIR，按 UUID 写入 /etc/fstab"
    if (( DRY_RUN )); then
        log "dry-run 完成：未修改磁盘、/etc/fstab 或挂载状态"
        exit 0
    fi

    # 所有问题都在写盘前问完。
    if (( ! ASSUME_YES )); then
        while (( ! FORMAT )); do
            IFS=$' \t' read_prompt -p '确认写入 /etc/fstab 并挂载？[y/n]：' answer || die 'B4 未收到确认，已取消'
            case ${answer,,} in
                y|yes) break ;;
                n|no) die '用户取消' ;;
                *) log '请输入 y 或 n' ;;
            esac
        done
        ask_yes '是否先备份 /etc/fstab？' BACKUP
    fi
    if (( FORMAT )); then
        read_prompt -p "将对 $DEVICE 分区、格式化为 $FS_TYPE 并写入 /etc/fstab，继续？输入 YES：" answer || die 'B4 未收到确认'
        [[ $answer == YES ]] || die 'B4 已取消初始化'
    fi

    check_destination
    if (( ! FORMAT )); then
        check_existing
        [[ $(blkid -p -s UUID -o value "$DEVICE") == "$planned_uuid" ]] || die 'B4 确认期间设备 UUID 发生变化，停止挂载'
    fi
    mkdir -p -- "$TARGET_DIR" || die "B2 无法创建挂载目录 $TARGET_DIR，请检查上级目录权限，未写入磁盘"
    if (( FORMAT )); then
        initialize_disk
        DEVICE=$NEW_PART
    fi

    # 先挂载验证，成功后才原子写入 fstab。
    NEW_PART=$DEVICE
    PERSIST=1
    mount_rebuilt
    df -hT -- "$TARGET_DIR" ||
        printf '提示：挂载已完成，但无法显示 %s 的容量信息，请手动执行 df -hT 检查。\n' "$TARGET_DIR" >&2
}

if (( MENU_ACTIVE )); then
    run_menu
else
    run_action
fi
