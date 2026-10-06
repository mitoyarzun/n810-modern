// The native modules of maemo-react-host.

declare module 'maemo:app' {
  /** Stop the application with an exit code. */
  export function quit(code?: number): void;
  /** The path of the application module, then its arguments. */
  export const args: string[];
  /** The maemo-react version, for example "0.1.0". */
  export const version: string;
  /** 'hildon' on the tablet, 'desktop' in the desktop dev host. */
  export const platform: 'hildon' | 'desktop';
}

declare module 'maemo:gobject' {
  export type Handle = number;
  export function create(type: string): Handle;
  export function set(h: Handle, prop: string, value: unknown): void;
  export function get(h: Handle, prop: string): unknown;
  export function reset(h: Handle, prop: string): void;
  export function connect(h: Handle, signal: string, fn: (...args: any[]) => unknown): number;
  export function childSet(parent: Handle, child: Handle, prop: string, value: unknown): void;
  export function childGet(parent: Handle, child: Handle, prop: string): unknown;
  export function call(h: Handle, helper: string, ...args: unknown[]): unknown;
  export function destroy(h: Handle): void;
}

declare module 'maemo:http' {
  export interface RequestOptions {
    url: string;
    method?: string;
    headers?: Array<[string, string]>;
    body?: ArrayBuffer | null;
    timeoutMs?: number;
    followRedirects?: boolean;
  }
  export type HttpEvent =
    | { type: 'headers'; status: number; statusText: string; url: string; redirected: boolean; headers: Array<[string, string]> }
    | { type: 'data'; chunk: ArrayBuffer }
    | { type: 'end' }
    | { type: 'error'; message: string; code: number };
  export function request(options: RequestOptions, onEvent: (event: HttpEvent) => void): number;
  export function abort(id: number): void;
}

declare module 'maemo:debug' {
  export function stats(): { handles: number; closures: number; jsMallocSize: number };
  /** Milliseconds spent in GTK setters and layout helpers since the last call. */
  export function bridgeTime(): number;
  /** Paint all pending changes now, and wait for the X server. */
  export function flushPaint(): void;
  export function cpu(): { governor: string; kHz: number | null } | null;
  export function gc(): void;
}
