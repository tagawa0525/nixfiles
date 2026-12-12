# =============================================================================
# t14g4 (ThinkPad T14 4th Gen) 固有の設定
# =============================================================================
# このホストのみに適用される設定。
# 共通設定は modules/profiles/、ブート設定は modules/boot-lanzaboote.nix を参照。
# =============================================================================

{
  imports = [
    ./hardware-configuration.nix # nixos-generate-config で生成されたハードウェア設定
    ../../modules/boot-lanzaboote.nix # Secure Boot共通設定
    # ../../modules/boot-initial.nix # Non Secure Boot共通設定 (新規ホスト初期セットアップ用テンプレ)
    ../../modules/profiles/laptop.nix # Laptop 共通（TLP、distributed-builds/client）
    ../../modules/profiles/workstation.nix # GUI 開発機共通（COSMIC、fcitx5、virt-manager 等）
    ../../modules/users/tagawa.nix # 住人: tagawa
    ../../modules/slurm/submit.nix # r995 の Slurm に投入する
    ./xlc-github-backup.nix # xlc を r995 から GitHub にミラーする
    ./karinavi-fetch.nix # Lineage Classic の狩りNAVI を毎日取る
  ];

  # networking.hostName はディレクトリ名から flake.nix の mkHost が自動設定する

  # ===========================================================================
  # 電源管理（ホスト固有: TLP 充電閾値）
  # ===========================================================================
  # 据え置き運用が中心のため充電上限を 70% に制限してリチウムイオンの劣化を抑制。
  # 出張等で満充電したい時は `sudo tlp fullcharge BAT0` で一時解除（再起動で復帰）。
  services.tlp.settings = {
    START_CHARGE_THRESH_BAT0 = 65;
    STOP_CHARGE_THRESH_BAT0 = 70;
  };

  # ===========================================================================
  # システムバージョン
  # ===========================================================================
  # NixOSの互換性バージョン。初回インストール時のバージョンを維持。
  # アップグレード時も変更しないこと（データ移行の問題を避けるため）
  system.stateVersion = "26.05";
}
