import type { ContainerCreateOptions } from 'dockerode';
import type { SandboxLimits, SandboxOptions } from './types.ts';

export const DEFAULT_LIMITS: SandboxLimits = {
  cpus: 1,
  memoryMb: 1024,
  pids: 256,
  tmpMb: 256,
  workspaceMb: 1024,
};

export const SANDBOX_LABEL = 'tarebox.sandbox';
export const OWNER_LABEL = 'tarebox.owner';

const MB = 1024 * 1024;
const GB_IN_MB = 1024;

// gVisor keeps everything a sandbox writes in one file that grows 1 GiB at a time, and Docker reports
// that file's full length, so there the limit only works in whole GiB.
export function diskLimitMb({ limits, runtime }: Pick<SandboxOptions, 'limits' | 'runtime'>) {
  const mb = limits?.workspaceMb ?? DEFAULT_LIMITS.workspaceMb;
  return runtime === 'runsc' ? Math.ceil(mb / GB_IN_MB) * GB_IN_MB : mb;
}

export function containerSpec(opts: SandboxOptions): ContainerCreateOptions {
  const limits = { ...DEFAULT_LIMITS, ...opts.limits };

  return {
    Image: opts.image,
    User: '1000:1000',
    WorkingDir: '/workspace',
    Labels: {
      ...opts.labels,
      [SANDBOX_LABEL]: '1',
      ...(opts.owner ? { [OWNER_LABEL]: opts.owner } : {}),
    },
    HostConfig: {
      ...(opts.runtime ? { Runtime: opts.runtime } : {}),
      NetworkMode: opts.network === 'bridge' ? 'bridge' : 'none',
      CapDrop: ['ALL'],
      SecurityOpt: ['no-new-privileges'],
      NanoCpus: Math.round(limits.cpus * 1e9),
      Memory: limits.memoryMb * MB,
      MemorySwap: limits.memoryMb * MB,
      PidsLimit: limits.pids,
      Tmpfs: {
        '/tmp': `rw,exec,nosuid,nodev,size=${limits.tmpMb}m`,
        '/var/tmp': `rw,noexec,nosuid,nodev,size=${limits.tmpMb}m`,
        '/run/lock': 'rw,noexec,nosuid,nodev,size=1m',
      },
    },
  };
}
