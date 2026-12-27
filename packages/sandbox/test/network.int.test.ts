import { describe, expect, it } from 'vitest';
import { createSandbox } from '../src/docker.ts';

const image = process.env.SANDBOX_IMAGE ?? 'tarebox-sandbox:dev';
const runtime = process.env.SANDBOX_RUNTIME === 'runsc' ? 'runsc' : 'runc';
const reach = `node -e "fetch('https://registry.npmjs.org/').then(r => console.log(r.status), e => { console.log('blocked'); process.exit(7) })"`;
// by address, so it can't fail on the name lookup alone
const reachAddress = `node -e "const s=require('net').connect(443,'1.1.1.1',()=>{console.log('open');process.exit(0)});const no=()=>{console.log('blocked');process.exit(7)};s.on('error',no);setTimeout(no,5000)"`;
// gVisor doesn't notice its network is gone: calls hang until they time out instead of failing
const gvisor = runtime === 'runsc';
const CUT_OFF = gvisor ? 124 : 7;
const countSleeps = `for p in /proc/[0-9]*; do tr '\\0' ' ' < $p/cmdline 2>/dev/null; echo; done | grep -c '^sleep 300' || true`;

describe('setup network', () => {
  it('has no network by default', async () => {
    const box = await createSandbox({ image, runtime });
    try {
      expect((await box.exec(reach, { timeoutMs: 20_000 })).exitCode).toBe(7);
    } finally {
      await box.destroy();
    }
  });

  it('reaches the registry during setup, then loses the network for good', async () => {
    const box = await createSandbox({ image, runtime, network: 'bridge' });
    try {
      const online = await box.exec(reach, { timeoutMs: 30_000 });
      expect(online).toMatchObject({ exitCode: 0, stdout: '200\n' });
      expect((await box.exec(reachAddress)).stdout).toBe('open\n');

      await box.exec('setsid sleep 300 > /dev/null 2>&1 &');
      await box.killStrays();
      await box.disconnectNetwork();

      expect((await box.exec(countSleeps)).stdout.trim()).toBe('0');
      expect((await box.exec(reach, { timeoutMs: 10_000 })).exitCode).toBe(CUT_OFF);
      expect((await box.exec(reachAddress)).stdout).toBe('blocked\n');
      if (!gvisor) {
        const ifaces = await box.exec('ls /sys/class/net');
        expect(ifaces.stdout.trim().split('\n')).toEqual(['lo']);
      }
    } finally {
      await box.destroy();
    }
  });

  it.runIf(gvisor)('refuses to rejoin the network on gVisor', async () => {
    const box = await createSandbox({ image, runtime, network: 'bridge' });
    try {
      await box.disconnectNetwork();
      await expect(box.connectNetwork()).rejects.toThrow(/gVisor/);
    } finally {
      await box.destroy();
    }
  });

  it.skipIf(gvisor)('can rejoin the network after setup and leave it again', async () => {
    const box = await createSandbox({ image, runtime, network: 'bridge' });
    try {
      await box.disconnectNetwork();
      await box.connectNetwork();
      expect((await box.exec(reach, { timeoutMs: 30_000 })).stdout).toBe('200\n');
      await box.disconnectNetwork();
      expect((await box.exec(reach, { timeoutMs: 20_000 })).exitCode).toBe(7);
    } finally {
      await box.destroy();
    }
  });

  it('refuses to connect a sandbox created offline', async () => {
    const box = await createSandbox({ image, runtime });
    try {
      await expect(box.connectNetwork()).rejects.toThrow(/without a network/);
    } finally {
      await box.destroy();
    }
  });

  it('can disconnect twice without failing', async () => {
    const box = await createSandbox({ image, runtime, network: 'bridge' });
    try {
      await box.disconnectNetwork();
      await expect(box.disconnectNetwork()).resolves.toBeUndefined();
    } finally {
      await box.destroy();
    }
  });
});
