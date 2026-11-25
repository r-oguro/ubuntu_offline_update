packages=(
  "linux-headers-$(uname -r)"
  nvidia-driver-595-server-open
  nvidia-fabricmanager
  libnvsdm
  libnvidia-nscq
)
# sudo apt-get install --dry-run "${packages[@]}"  # パッケージの依存関係を確認するためのシミュレーション
sudo apt-offline set ./ulist/nvidia-595-server-open.ulist --install-packages "${packages[@]}"
