/*
 * Gives the keys of the N810's keyboard to the X server.
 *
 * On a tablet, HAL and Nokia's closed input method do this. Neither can here,
 * and Xomap has no option for it, so this reads the keyboard and sends the
 * keys with the XTEST extension.
 *
 * It has its own _start, because the crt files of today's glibc need symbols
 * that the tablet's glibc 2.5 does not have. See build-system.py.
 */
#include <X11/Xlib.h>
#include <fcntl.h>
#include <unistd.h>

/* A struct input_event of the tablet: its time has two 32-bit fields, but the
 * headers of a new glibc can have 64-bit ones. */
struct key_event {
    unsigned int seconds, microseconds;
    unsigned short type, code;
    int value;
};
#define EV_KEY 1
#define KEY_FN 464 /* X has no such keycode: Nokia's layout has Fn at 208 + 8 */

/* X11/extensions/XTest.h, which few computers have. */
extern int XTestFakeKeyEvent(Display *, unsigned int, Bool, unsigned long);

void _start(void)
{
    Display *display;
    struct key_event event;
    int keyboard = open("/dev/input/event0", O_RDONLY);

    if (keyboard < 0)
        _exit(1);
    while (!(display = XOpenDisplay(":0")))
        usleep(100000);
    while (read(keyboard, &event, sizeof(event)) == sizeof(event)) {
        unsigned int code = event.code == KEY_FN ? 208 : event.code;

        /* Value 2 is a repeat: X makes its own. */
        if (event.type == EV_KEY && event.value != 2 && code + 8 < 256) {
            XTestFakeKeyEvent(display, code + 8, event.value, CurrentTime);
            XFlush(display);
        }
    }
    _exit(1);
}
