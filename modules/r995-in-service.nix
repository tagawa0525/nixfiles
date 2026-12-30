# r995 が動いているか。r995 を長く止める間は false にする。ラップトップは、ビルドを r995 に投げず手元だけでビルドし
# （./nix-distributed-builds/client.nix）、r995 の ~/github の NFS をマウントしない（./slurm/submit.nix）。
# マウントを残すと、止めている間に何かが入口に触れるたびにマウントが失敗し、failed の unit が残って、次の
# nixos-rebuild switch が終了コード 4 で終わる（nix-rebuild update はそれで lock を戻す）。r995 を戻したら true に
# 戻す（#724）
false
