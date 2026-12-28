/*
 * Gives the keys of the N810's keyboard to the X server.
 *
 * On a tablet, HAL and Nokia's closed input method do this. Neither can here,
 * and Xomap has no option for it, so this reads the keyboard and sends the
 * keys with the XTEST extension.
 *
 * It also repeats a key that stays down, in place of the X server. The server
 * repeats by the clock: when a program keeps the slow tablet busy, the release
 * of the key waits, and one letter becomes twenty. Here a waiting release is
 * always read before the next repeat.
 *
 * It has its own _start, because the crt files of today's glibc need symbols
 * that the tablet's glibc 2.5 does not have. See build-system.py.
 */
#include <X11/Xlib.h>
#include <fcntl.h>
#include <poll.h>
#include <sys/times.h>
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

#define FIRST_REPEAT 60 /* in ticks of times(), which are 10 ms */
#define NEXT_REPEAT 5

/* X11/extensions/XTest.h, which few computers have. */
extern int XTestFakeKeyEvent(Display *, unsigned int, Bool, unsigned long);

/* Shift, Ctrl and Fn do not repeat. */
static int repeats(unsigned int code)
{
    return code != 42 && code != 54 && code != 29 && code != 97 && code != 208;
}

void _start(void)
{
    Display *display;
    struct key_event event;
    struct tms unused;
    unsigned int held = 0; /* the key that repeats */
    clock_t next = 0;      /* when */
    int keyboard = open("/dev/input/event0", O_RDONLY);

    if (keyboard < 0)
        _exit(1);
    while (!(display = XOpenDisplay(":0")))
        usleep(100000);
    XAutoRepeatOff(display);
    XFlush(display);
    for (;;) {
        struct pollfd input = { keyboard, POLLIN, 0 };
        int wait = (int)(next - times(&unused));

        if (poll(&input, 1, !held ? -1 : wait > 0 ? wait * 10 : 0) > 0) {
            unsigned int code;

            if (read(keyboard, &event, sizeof(event)) != sizeof(event))
                break;
            code = event.code == KEY_FN ? 208 : event.code;
            /* Value 2 is a repeat of the kernel. */
            if (event.type != EV_KEY || event.value == 2 || code + 8 >= 256)
                continue;
            XTestFakeKeyEvent(display, code + 8, event.value, CurrentTime);
            if (event.value && repeats(code)) {
                held = code;
                next = times(&unused) + FIRST_REPEAT;
            } else if (code == held) {
                held = 0;
            }
        } else if (held && next - times(&unused) <= 0) {
            XTestFakeKeyEvent(display, held + 8, False, CurrentTime);
            XTestFakeKeyEvent(display, held + 8, True, CurrentTime);
            next = times(&unused) + NEXT_REPEAT;
        }
        XFlush(display);
    }
    _exit(1);
}
