export interface Explained { friendly: string; detail: string; next: string; }

const BY_STAGE: Record<string, Explained> = {
  check: { friendly: 'Windows could not enable the features the engine needs.', detail: 'VirtualMachinePlatform did not turn on.', next: 'Restart and try again, or enable Virtual Machine Platform by hand in Windows Features.' },
  wsl: { friendly: 'The Linux layer would not install.', detail: 'wsl --install did not complete.', next: 'Restart, then run the installer again as administrator.' },
  rootfs: { friendly: 'The Ubuntu download did not finish.', detail: 'Either the network dropped or the checksum did not match.', next: 'Check the connection and try again; the partial file is discarded automatically.' },
  import: { friendly: 'The engine image could not be created.', detail: 'wsl --import failed, usually for disk space or a leftover distro.', next: 'Free up 15 GB, then remove everything and start over.' },
  provision: { friendly: 'OpenFOAM would not install inside the engine.', detail: 'apt or the OpenFOAM repository failed.', next: 'Try again; if it repeats, save diagnostics and send them on.' },
  verify: { friendly: 'The engine installed but the test shot failed.', detail: 'checkMesh did not pass on a stock block.', next: 'Save diagnostics — this is a bug, not your machine.' },
};

export function explain(stage: string, message: string): Explained {
  const base = BY_STAGE[stage] ?? BY_STAGE.check!;
  return { ...base, detail: `${base.detail} (${message})` };
}
