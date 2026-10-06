// The prelude: web-standard globals for maemo-react applications. The host
// runs this module before the application.
import { installConsole } from './console.js';
import { TextDecoder, TextEncoder } from './encoding.js';
import { URL, URLSearchParams } from './url.js';

installConsole(globalThis.console);

function define(name, value) {
  Object.defineProperty(globalThis, name, { value, writable: true, configurable: true, enumerable: false });
}

define('TextEncoder', TextEncoder);
define('TextDecoder', TextDecoder);
define('URL', URL);
define('URLSearchParams', URLSearchParams);
define('queueMicrotask', function queueMicrotask(fn) {
  if (typeof fn !== 'function') throw new TypeError('queueMicrotask: the argument must be a function');
  Promise.resolve().then(() => fn());
});
