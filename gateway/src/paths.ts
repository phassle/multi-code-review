// Host paths the harness passes (C:\Users\... on Windows) and the container
// paths where MCR_ROOT is mounted. Pure: callers pass the roots.

import { posix, win32 } from 'node:path';

/** Translate a Windows host path into the Linux path where MCR_ROOT is mounted. */
export function containerPath(path: string, mcrRoot: string, hostRoot = process.env.MCR_HOST_ROOT): string {
  if (!hostRoot || !/^[A-Za-z]:[\\/]|^\\\\/.test(path)) return path;
  const inside = win32.relative(win32.resolve(hostRoot), win32.resolve(path));
  if (inside === '') return mcrRoot;
  if (win32.isAbsolute(inside) || inside === '..' || inside.startsWith(`..\\`)) {
    throw new Error(`${path} is outside MCR_ROOT (${hostRoot}); widen MCR_ROOT in the compose setup to review it`);
  }
  return posix.join(mcrRoot, ...inside.split('\\'));
}

/** Translate a mounted container path back to the path the calling harness uses. */
export function hostPath(path: string, mcrRoot: string, hostRoot = process.env.MCR_HOST_ROOT): string {
  // Same root (Unix): nothing to map, and a symlinked MCR_ROOT must not look like outside.
  if (!hostRoot || hostRoot === mcrRoot) return path;
  const inside = posix.relative(mcrRoot, path);
  if (inside === '') return hostRoot;
  if (inside === '..' || inside.startsWith('../') || posix.isAbsolute(inside)) {
    throw new Error(`${path} is outside MCR_ROOT (${mcrRoot})`);
  }
  // Compose sets MCR_HOST_ROOT on every host: only a Windows root takes Windows separators.
  return (/^[A-Za-z]:[\\/]|^\\\\/.test(hostRoot) ? win32 : posix).resolve(hostRoot, ...inside.split('/'));
}
