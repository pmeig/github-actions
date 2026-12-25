# emulator helpers, only definitions: source it, nothing runs.

# sets the array gpu_docker, the Docker arguments giving the GPU of the host (WSL2) to a container, when GPU_ENABLED is 'true'
gpu_args() {
  gpu_docker=()
  if [ "${GPU_ENABLED:-false}" == 'true' ]
  then
    # shellcheck disable=SC2034
    gpu_docker=(--device /dev/dxg -v /usr/lib/wsl:/usr/lib/wsl:ro -e LD_LIBRARY_PATH=/usr/lib/wsl/lib -e GALLIUM_DRIVER=d3d12 -e MESA_D3D12_DEFAULT_ADAPTER_NAME=NVIDIA)
  fi
}
