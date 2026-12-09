sudo apt-get update
bash download_deb_apt-offline.sh
sudo apt-offline set sig/update.sig --update
sudo apt-offline get sig/update.sig --bundle bundle/update.zip
bash manage_repo_keys.sh get-keys noble amd64 docker nvidia-container cuda2404
echo "対象ホストへコピーするファイルを作成しました"
echo "    apt-offline-pkg.tar.gz"
echo "    sig/update.sig"
echo "    bundle/update.zip"
echo "    repo-keys/*"
