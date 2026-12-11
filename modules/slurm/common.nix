# =============================================================================
# Slurm の共通設定（r995 で計算し、各ホストから投入する）
# =============================================================================
# 管理（slurmctld）と計算（slurmd）は r995 だけで動かす（./server.nix）。ほかのホストは
# 命令のツールだけを持ち、Tailscale 経由で r995 に投入する（./submit.nix）。全ホストで同じ
# slurm.conf と同じ munge の鍵（secrets/slurm/munge.key を sops で復号したもの）を使う。
#
# 使い方の例（どのホストからでも）:
#   ~/.claude/scripts/slurm-run.sh --class <区分> --ref '<参照>' --purpose '<目的>' -t <見積もり> <名前> '<コマンド>'
#                                                  # 投げて終わるまで待つ（区分 timed のほかは main。割り込まれうる）
#   ~/.claude/scripts/slurm-queue.sh               # 待ち行列を区分と目的つきで見る（ORDER: の行は区分の順に並べるコマンド）
#   scontrol top <ジョブ番号>,…                    # 待っている自分のジョブを、並べた順に先頭へ
#   ~/.claude/scripts/slurm-run.sh --class timed …  # 時間を記録する。パーティション timed で、main のジョブを止めて実行する
#   scancel <ジョブ番号>                                               # 取り消す
#
# ジョブは r995 の上で、投入したときのディレクトリで走る。ほかのホストからは /mnt/r995/github
# （r995 の ~/github を NFS で自動マウント。./nfs-entry.nix）の下で投入する（./submit.nix）。
# --export=ALL は、nix の開発シェルの PATH などをジョブに渡すため。
# =============================================================================
{ config, ... }:

let
  controller = "r995";
in
{
  sops.secrets.munge-key = {
    format = "binary";
    sopsFile = ../../secrets/slurm/munge.key;
    owner = "munge";
    group = "munge";
    mode = "0400";
    # 鍵を替えたら、古い鍵を持ったままの munged が別のホストと認証できなくなるので再起動する
    restartUnits = [ "munged.service" ];
  };
  services.munge.password = config.sops.secrets.munge-key.path;

  # squeue の既定の表示に、名前、CPU 数（%C）、優先度（%Q）、経過、見積もり（%l）、開始の見込み（%S）、
  # 連絡先（%k）を出す。優先度は scontrol top と nice で下がった分を読むため（docs/adr/0030）。パーティション（%P）は、
  # 時間を記録する timed のジョブと、それに止められた main のジョブ（SUSPENDED）を見分けるため（docs/adr/0052、docs/adr/0053）
  environment.variables.SQUEUE_FORMAT = "%.6i %.6P %.24j %.9T %.5C %.8Q %.10M %.10l %.19S %k";

  services.slurm = {
    clusterName = controller;
    controlMachine = controller;
    # メモリは消費する資源として数えない（CR_Core）ので、RealMemory は目安。OS の分を残す
    nodeName = [
      "${controller} CPUs=32 Sockets=1 CoresPerSocket=16 ThreadsPerCore=2 RealMemory=86000 State=UNKNOWN"
    ];
    # 既定の main のジョブは割り込まれうる。時間を記録する timed のジョブ（slurm-run.sh --timed）は、PriorityTier の低い
    # main の走っているジョブを止めて（SUSPEND）実行し、終わると main のジョブが続きから再開する。別のパーティションに
    # するのは、同じパーティションの割り込みが止めたままにせず時間を分け合うため。
    # OverSubscribe=NO のパーティションのジョブは割り込まれないので FORCE:1（割り込みだけを許し、通常の共有は許さない）。
    # timed は PreemptMode=OFF で割り込まれず、timed のジョブどうしも止め合わない。timed の FORCE:1 は、割り込む側も含めて SUSPEND で割り込むパーティションを
    # すべて FORCE にするという Slurm の文書（preempt.html の OverSubscribe）の構成に合わせるため。PriorityJobFactor は両方とも既定の 1 のままにし、基礎の優先度
    # （PriorityWeightPartition）をどちらのジョブにも同じにする（docs/adr/0052、docs/adr/0053、docs/adr/0030）
    partitionName = [
      "main Nodes=${controller} Default=YES MaxTime=INFINITE State=UP OverSubscribe=FORCE:1 PriorityTier=1"
      "timed Nodes=${controller} Default=NO MaxTime=INFINITE State=UP OverSubscribe=FORCE:1 PriorityTier=2 PreemptMode=OFF"
    ];
    extraConfig = ''
      SelectType=select/cons_tres
      SelectTypeParameters=CR_Core
      # 再起動やスリープで slurmd が止まっても、戻ればノードを使える状態にする
      ReturnToService=2
      # PriorityTier の高いパーティション（timed）のジョブが、低いパーティション（main）のジョブを止める。SUSPEND は
      # 止めたジョブを再開する gang scheduler（GANG）を要する。メモリは数えない（CR_Core）ので、止めたジョブと
      # timed のジョブの合計は投げる側が数える（docs/adr/0052、docs/adr/0053）
      PreemptType=preempt/partition_prio
      PreemptMode=SUSPEND,GANG
      # 一般ユーザーが待っている自分のジョブの順番を変えられるようにする（scontrol top。claude-harness の docs/adr/0007）
      SchedulerParameters=enable_user_top
      # 優先度を「10000 + 待った分 − nice」にする。投げた順に走り、scontrol top が付けた nice は何分ぶん
      # 後ろに回したかの意味になる。基礎は、投げたばかりのジョブを優先度 1 にしないため（scontrol top は
      # 優先度 1 のジョブを下げる対象から外す）。Age の重みは PriorityMaxAge の既定（7 日 = 10080 分）と同じ数で、
      # 1 分に 1 上がる。すべてのパーティションの PriorityJobFactor が既定の 1 であることを前提にする（docs/adr/0030、docs/adr/0052）
      PriorityWeightPartition=10000
      PriorityWeightAge=10080
      PriorityCalcPeriod=1
      # --time は待ち行列の見込みのための見積もりとして使い、超えても止めない（claude-harness の docs/adr/0007）
      OverTimeLimit=UNLIMITED
      # 終わったジョブを 1 行ずつ書き、見積もり（TimeLimit）と実際の時間を後から読めるようにする（claude-harness の docs/adr/0017）。
      # 書くのは slurmctld だけで、置き場は ./server.nix の tmpfiles。slurm.conf は全ホストで同じにする
      # accounting は r995 の slurmdbd に置く（docs/adr/0031）
      AccountingStorageType=accounting_storage/slurmdbd
      AccountingStorageHost=${controller}
      # ジョブのメモリと CPU の使用量を集め、sacct の MaxRSS などに残す
      JobAcctGatherType=jobacct_gather/linux
      JobCompType=jobcomp/filetxt
      JobCompLoc=/var/log/slurm/job_completions
    '';
  };
}
