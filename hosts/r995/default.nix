# =============================================================================
# r995 (デスクトップ) 固有の設定
# =============================================================================
# Ryzen 9950X + AMD Radeon Graphics のハイエンドデスクトップ設定。
# 共通設定は modules/profiles/、ブート設定は modules/boot-lanzaboote.nix を参照。
# =============================================================================
{ lib, pkgs, ... }:

let
  # KVM HIDハブ復旧スクリプト。手動実行（SSH経由）と自動復旧サービスの両方で使う
  kvm-hid-reset = pkgs.writeShellApplication {
    name = "kvm-hid-reset";
    runtimeInputs = [ pkgs.coreutils ];
    text = builtins.readFile ./kvm-hid-reset.sh;
  };

  # devcoredump 退避スクリプト。udev 経由の devcoredump-save@ サービスから使う
  devcoredump-save = pkgs.writeShellApplication {
    name = "devcoredump-save";
    runtimeInputs = [ pkgs.coreutils ];
    text = ''
      dev="$1" # 例: devcd1
      src="/sys/class/devcoredump/$dev"
      dest=/var/lib/devcoredump
      mkdir -p "$dest"
      # failing_device は障害元デバイス（例: PCI の 0000:72:00.0）への symlink
      failing="$(basename "$(readlink -f "$src/failing_device")")"
      # $dev を含めることで同一秒内に複数の dump が発生しても衝突しない
      # （devcdN は解放されるまで再利用されないため同時存在中は一意）
      out="$dest/$(date +%Y%m%d-%H%M%S)-$dev-$failing.dump"
      cp "$src/data" "$out"
      # data への書き込みは dump の解放。保持したままだと同一デバイスの
      # 次の障害が capture されないため、退避後は即座に解放する
      echo 1 > "$src/data"
      echo "saved: $out"
    '';
  };
in
{
  imports = [
    ./hardware-configuration.nix # nixos-generate-config で生成されたハードウェア設定
    ../../modules/boot-lanzaboote.nix # Secure Boot共通設定
    # ../../modules/boot-initial.nix # Non Secure Boot共通設定 (新規ホスト初期セットアップ用テンプレ)
    ../../modules/profiles/desktop.nix # Desktop 共通（distributed-builds/builder）
    ../../modules/profiles/workstation.nix # GUI 開発機共通（COSMIC、fcitx5、virt-manager 等）
    ../../modules/nix-auto-update.nix # 毎朝の flake update + 全ホスト検証 + push
    ../../modules/users/tagawa.nix # 住人: tagawa
    ../../modules/slurm/server.nix # 重い計算の待ち行列（Slurm の管理と計算）
    ./ghidra.nix # Ghidra のヘッドレス解析（GHIDRA_INSTALL_DIR、JAVA_HOME）
    ./ncsoft-share.nix # NC の解析資料の Samba 共有（tailscale0 だけ）
  ];

  # ===========================================================================
  # r995 にだけ入れる SSH の鍵
  # ===========================================================================
  # Windows のデスクトップ（DSKTP-7900K。このリポジトリで管理しないホスト）から、Tailscale 越しに r995 へ入り、
  # r995 の上で Slurm にジョブを投げる（Windows では modules/slurm/submit.nix の命令のツールと NFS を使えない）。
  # modules/home/users/tagawa/keys/ の鍵は、modules/users/tagawa.nix が tagawa の住むすべてのホストに入れるので、r995 にだけ要る鍵はここに置く
  # （リストは keys/ の鍵と合わさる）。
  users.users.tagawa.openssh.authorizedKeys.keyFiles = [ ./keys/dsktp-7900k.pub ];

  # ===========================================================================
  # AMD GPU設定
  # ===========================================================================
  # ドライバはカーネルの amdgpu + Mesa が自動で使われるため明示指定は不要。
  # enable32Bit は Steam/Wine 等の32bitアプリを使う場合に programs.steam.enable
  # 等が自動で有効化する。OpenCL (rocmPackages.clr) は開発用途ならプロジェクトの
  # devShell で OCL_ICD_VENDORS を指定すれば足りるためシステム側には置かない。
  hardware.graphics.enable = true; # Vulkan / OpenGL サポート

  # ===========================================================================
  # Bluetooth (MediaTek mt7925e コンボチップ)
  # ===========================================================================
  hardware.bluetooth.enable = true;
  hardware.bluetooth.powerOnBoot = true;

  # MT7925のファームウェアはUSB autosuspendのremote wakeupを正しく処理できず、
  # BT USBインターフェースが応答しなくなる既知の不具合がある。
  # https://bugzilla.redhat.com/show_bug.cgi?id=2372880
  # 対策は当該デバイス (13d3:3602) 限定の udev ルール（下記
  # services.udev.extraRules）。以前は usbcore.autosuspend=-1 で全USBの
  # autosuspend を止めていたが、KVM・ハブ等の無関係なデバイスまで巻き込む
  # ため範囲を絞った。BTハングが再発する場合は btusb.enable_autosuspend=0
  # （btusb 全体）への拡大を検討する。

  # networking.hostName はディレクトリ名から flake.nix の mkHost が自動設定する

  # ===========================================================================
  # Atuin サーバー（シェル履歴同期）
  # ===========================================================================
  # 常時通電のデスクトップ機を全ホスト共通の同期サーバーとする。
  # クライアント側（programs.atuin）は modules/home/parts/shell.nix を参照。
  # 履歴は E2E 暗号化された上で送られるため、サーバーは平文を復号できない。
  services.atuin = {
    enable = true;
    # 0.0.0.0 でlistenし、到達制御はファイアウォール（tailscale0のみ）で行う。
    # Tailscale 名 "r995" で他ホストから http://r995:8888 に接続する。
    host = "0.0.0.0";
    port = 8888;
    # 全ホストの登録・login が完了済みのため新規アカウント作成を拒否する。
    # 新ホスト追加時も既存アカウントへの login は可能（true に戻す必要はない）。
    openRegistration = false;
    # database.createLocally = true（デフォルト）により PostgreSQL を
    # ローカルに自動作成する。
    # atuin は TCP ではなく UNIX ソケット経由で接続するため、PostgreSQL の
    # ポートを既定の 5432 から退避させても、URI に新ポートを指定すれば動く。
    # こうすることで 5432 を別用途の PostgreSQL に明け渡せる。
    database.uri = "postgresql:///atuin?host=/run/postgresql&port=15432";
  };

  # atuin-server は起動時に一度だけ DB へ接続し、失敗するとそのまま終了する。
  # NixOS モジュールは Restart を設定しないため、接続が一瞬でも通らないと
  # 次回の再起動まで failed のまま放置される。
  # 実際に踏んだのは nscd の一時停止中に DynamicUser 名を解決できず
  # peer 認証が user "unknown" で拒否されるレース（nscd 側は
  # modules/profiles/base.nix で対処済み）。PostgreSQL 側の起動遅れでも
  # 同じことが起きうるため、失敗時は間隔を空けて再試行させる。
  systemd.services.atuin.serviceConfig = {
    Restart = "on-failure";
    RestartSec = "10s";
  };

  # atuin 用に作られる PostgreSQL を既定の 5432 から退避させ、衝突を避ける。
  services.postgresql.settings.port = 15432;

  # ===========================================================================
  # nucrawler（原子力ニュースの巡回・和訳・要約・推薦）
  # ===========================================================================
  # 常時通電のデスクトップ機で timer（巡回 03/10/16/22 時、依頼の和訳 15 分ごと）
  # と Web UI を動かし、スマホからは Tailscale 経由で http://r995:8080 を開く。
  # 要約・和訳は tagawa の claude（サブスクリプション）で行うので、tagawa の
  # user unit として動かす。https://github.com/tagawa0525/nucrawler
  home-manager.users.tagawa.services.nucrawler = {
    enable = true;
    # 0.0.0.0 で listen し、到達制御はファイアウォール（tailscale0 のみ）で行う。
    # Web UI に認証は無いので、LAN には開けない
    settings.web.bind = "0.0.0.0:8080";
    # 記事と好みの embedding を作るローカルのサーバー（text-embeddings-inference で
    # cl-nagoya/ruri-v3-310m を rootless の Podman で動かす。127.0.0.1:8090）。
    # [embedding] もこれを呼ぶよう既定で設定される。LLM の枠を使わずに全員の記事を採点し、
    # nucrawler eval で LLM の採点と比べる（nucrawler の計画 010）
    embeddingServer.enable = true;
  };
  # 一時停止: 巡回（embedding のサーバーを起こす）と依頼の和訳の timer を timers.target から外す。
  # embedding のサーバー（podman のコンテナで約 27 GB）が Slurm の xlc のジョブ（60 GB 超）と重なり、
  # カーネルの OOM killer がジョブを殺した（2026-11-15 16:01）。巡回は Claude の利用枠も使う。
  # Slurm の長いジョブが終わったらこのブロックを消して戻す
  home-manager.users.tagawa.systemd.user.timers = {
    nucrawler-crawl.Install.WantedBy = lib.mkForce [ ];
    nucrawler-requests.Install.WantedBy = lib.mkForce [ ];
  };

  # user unit の timer をログインしていない間も動かす
  users.users.tagawa.linger = true;

  # Atuin サーバー・nucrawler への接続は Tailscale 経由のみ許可する。
  # openFirewall = true は全インターフェースに穴を開けるため使わず、
  # tailscale0 インターフェース限定でポートを開放する。
  networking.firewall.interfaces."tailscale0".allowedTCPPorts = [
    8888
    8080 # nucrawler の Web UI
  ];

  # ===========================================================================
  # Nix のビルドの優先度
  # ===========================================================================
  # r995 は計算（xlc、OpenMC）に使う。rebuild・自動更新・ノート PC から転送されるビルドが、
  # 計算の時間測定を乱さないよう、ビルドを idle の優先度で動かす。通常の優先度のタスクが動いている CPU や I/O
  # では、ビルドが道を譲る（CPU ごとの優先度なので、空きコアではビルドが進む）。メモリ帯域などの競合は残る。
  # COSMIC の system76-scheduler は新しいプロセスの方針を OTHER に戻すので、nix-daemon とその子孫は対象から外す。
  # スケジューラは /proc/<pid>/exe の実体のファイル名でプロセスを識別する。nix-daemon は nix への
  # symlink なので、名前は "nix-daemon" ではなく "nix" になる。
  # docs/adr/0011-exempt-nix-processes-by-exe-name.md
  nix.daemonCPUSchedPolicy = "idle";
  nix.daemonIOSchedClass = "idle";
  services.system76-scheduler.exceptions = [
    "nix"
    "include descends=\"nix\""
  ];

  # ===========================================================================
  # perf のカーネル側の記録
  # ===========================================================================
  # 計算（Slurm のジョブを含む）の性能を、一般ユーザーの権限の perf でカーネル側（ページフォルト、futex の待ち、
  # 呼び出しの連鎖、シンボル名）まで見る。sysctl は資格を見ないので、r995 のすべてのプロセス（サービス、コンテナ、
  # nixbld* のビルド、デスクトップ）に効く（カーネルのアドレスが見える）。ほかの人のアカウントを足すか共用にするときは見直す。
  # paranoid 1: 自分のプロセスのカーネル側の事象と呼び出しの連鎖を許す（既定の 2 はユーザー空間だけ）。
  # kptr_restrict 0: paranoid が 1 以下のときだけ、/proc/kallsyms のアドレスが一般ユーザーに見え、perf がカーネルの
  #   シンボル名を引ける（kernel/ksyms_common.c の kallsyms_show_value）。NixOS の既定の 1 のままでは名前が付かない。
  # docs/adr/0083-allow-own-process-kernel-profiling-on-r995.md
  boot.kernel.sysctl = {
    "kernel.perf_event_paranoid" = 1;
    "kernel.kptr_restrict" = 0;
  };

  # ===========================================================================
  # KVM HIDハブ復旧（手動コマンド + 自動復旧）
  # ===========================================================================
  # EIZO EV3895 内蔵KVMのHID用ハブは切替時にハングすることがあり、
  # キーボード・マウスが認識されなくなる。SSHから `kvm-hid-reset` を
  # 実行すれば再起動なしで復旧を試みられる。詳細は kvm-hid-reset.sh 参照。
  environment.systemPackages = [ kvm-hid-reset ];

  # KVM切替でHID用ハブ (2109:2817, 2ポート) が現れたら kvm-hid-watch を起動し、
  # 列挙の完了を待ってからHID欠落時のみ復旧を実行する。キーボードが死んだ
  # 状態では手動操作ができないため、ホスト側で自動復旧させる。
  # 同じ 2109:2817 の上流側ハブ (4ポート) は maxchild で除外する。
  services.udev.extraRules = ''
    ACTION=="add", SUBSYSTEM=="usb", ATTR{idVendor}=="2109", ATTR{idProduct}=="2817", ATTR{maxchild}=="2", TAG+="systemd", ENV{SYSTEMD_WANTS}+="kvm-hid-watch.service"
    # MT7925 BT: btusb が probe 時に有効化する autosuspend を打ち消す（Bluetoothセクション参照）
    ACTION=="add", SUBSYSTEM=="usb", ATTR{idVendor}=="13d3", ATTR{idProduct}=="3602", ATTR{power/control}="on"
    # devcoredump が生成されたら退避サービスを起動する（下記 devcoredump-save@ 参照）
    ACTION=="add", SUBSYSTEM=="devcoredump", TAG+="systemd", ENV{SYSTEMD_WANTS}+="devcoredump-save@%k.service"
  '';

  systemd.services.kvm-hid-watch = {
    description = "KVM HIDハブのハング検知と自動復旧";
    # 復旧のxhciリセットがハブ再列挙→udev再トリガーを誘発するため、
    # 復旧不能な場合に無限リセットループへ陥らないよう起動回数を制限する。
    # 復旧成功後の再トリガーは列挙済み判定で何もせず終了するので無害。
    startLimitIntervalSec = 600;
    startLimitBurst = 3;
    serviceConfig = {
      Type = "oneshot";
      # KVM切替後、正常なら全デバイスの列挙は5秒程度で完了する。
      # それを待ってから判定する（正常時は何もしない）。
      ExecStartPre = "${pkgs.coreutils}/bin/sleep 10";
      ExecStart = lib.getExe kvm-hid-reset;
    };
  };

  # ===========================================================================
  # devcoredump の自動退避
  # ===========================================================================
  # kernel 7.2 化（2026-08-22 未明の再起動）以降、amdgpu の GPU ページフォルト
  # → gfx ring timeout でセッションが落ちる事象が同日中に2件発生した（7.1.8
  # 時代の4日間はゼロ件）。上流 (drm/amd) 報告には devcoredump の添付がほぼ
  # 必須だが、カーネルは dump を既定5分で破棄するため手動では間に合わない。
  # udev で生成を検知し /var/lib/devcoredump/ へ即時退避する。
  # 発生が収まって不要になったらルールごと削除してよい。
  systemd.services."devcoredump-save@" = {
    description = "devcoredumpの退避 (%i)";
    serviceConfig = {
      Type = "oneshot";
      ExecStart = "${lib.getExe devcoredump-save} %i";
    };
  };

  # ===========================================================================
  # システムバージョン
  # ===========================================================================
  # NixOSの互換性バージョン。初回インストール時のバージョンを維持。
  # アップグレード時も変更しないこと（データ移行の問題を避けるため）
  system.stateVersion = "26.05";
}
