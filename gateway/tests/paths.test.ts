import { describe, expect, it } from 'vitest';
import { containerPath, hostPath } from '../src/paths.ts';

describe('host and container paths', () => {
  const containerRoot = '/mcr-root';
  const hostRoot = 'C:\\Users\\Example\\Source';

  it('maps a Windows host path into the mounted root', () => {
    expect(containerPath(`${hostRoot}\\repo\\src`, containerRoot, hostRoot)).toBe('/mcr-root/repo/src');
  });

  it('leaves container paths unchanged', () => {
    expect(containerPath('/mcr-root/repo', containerRoot, hostRoot)).toBe('/mcr-root/repo');
  });

  it('rejects sibling Windows paths', () => {
    expect(() => containerPath('C:\\Users\\Example\\Other', containerRoot, hostRoot)).toThrow(/outside MCR_ROOT/);
  });

  it('maps mounted paths back to Windows', () => {
    expect(hostPath('/mcr-root/repo/.mcr', containerRoot, hostRoot)).toBe(`${hostRoot}\\repo\\.mcr`);
  });

  it('keeps Unix host paths Unix', () => {
    expect(hostPath('/home/x/Source/repo/.mcr', '/home/x/Source', '/home/x/Source')).toBe('/home/x/Source/repo/.mcr');
  });

  it('leaves a realpath under a symlinked root alone when host and container roots match', () => {
    // MCR_ROOT=/home/x/Source -> /data/src; review.repoRoot comes from realpathSync.
    expect(hostPath('/data/src/repo', '/home/x/Source', '/home/x/Source')).toBe('/data/src/repo');
  });
});
