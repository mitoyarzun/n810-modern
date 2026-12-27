/*
 * The strip at the left of the screen, in the place of Maemo's task navigator,
 * so that applications get the 720 pixels that they have on a tablet.
 *
 * It also waits for the X server: it prints "@x" and returns when X is ready.
 * A child stays for the strip, gives the keys to X, starts the window manager, and prints
 * "@app" when the window manager shows the first application.
 *
 * About the keys: on a tablet, HAL tells the X server about the keyboard over
 * D-Bus. Neither runs here, and Xomap has no option for it, so the child reads
 * the keyboard and sends the keys with the XTEST extension.
 *
 * It has its own _start, because the crt files of today's glibc need symbols
 * that the tablet's glibc 2.5 does not have. See build-system.py.
 */
#include <X11/Xlib.h>
#include <X11/Xatom.h>
#include <X11/Xutil.h>
#include <fcntl.h>
#include <poll.h>
#include <string.h>
#include <unistd.h>

#define WIDTH 80
#define HEIGHT 480

/* A struct input_event of the tablet: its time has two 32-bit fields, but the
 * headers of a new glibc can have 64-bit ones. */
struct key_event {
    unsigned int seconds, microseconds;
    unsigned short type, code;
    int value;
};
#define EV_KEY 1
#define KEY_F6 64  /* the full screen key */
#define KEY_FN 464 /* X has no such keycode: Nokia's layout has Fn at 208 + 8 */

/* X11/extensions/XTest.h, which few computers have. */
extern int XTestFakeKeyEvent(Display *, unsigned int, Bool, unsigned long);

static void say(const char *text)
{
    if (write(1, text, strlen(text)) < 0)
        _exit(1);
}

static int count_windows(Display *display, Atom list)
{
    Atom type;
    int format;
    unsigned long count = 0, rest;
    unsigned char *data = NULL;

    if (XGetWindowProperty(display, DefaultRootWindow(display), list, 0, 64, False, XA_WINDOW,
                           &type, &format, &count, &rest, &data) != Success)
        return 0;
    if (data)
        XFree(data);
    return (int)count;
}

static void send_keys(Display *display, int keyboard)
{
    struct key_event event;

    while (read(keyboard, &event, sizeof(event)) == sizeof(event)) {
        unsigned int code = event.code == KEY_FN ? 208 : event.code;

        /* Value 2 is a repeat: X makes its own. */
        if (event.type == EV_KEY && event.value != 2 && code + 8 < 256)
            XTestFakeKeyEvent(display, code + 8, event.value, CurrentTime);
    }
    XFlush(display);
}

static int run(void)
{
    Display *display;
    Window root, window;
    XSetWindowAttributes attributes;
    XColor color;
    XEvent event;
    Atom dock, list;
    int screen, shown = 0;
    struct pollfd inputs[2];

    while (!(display = XOpenDisplay(":0")))
        usleep(20000);
    say("@x\n");

    /* The window manager comes after the strip, and must find it mapped. */
    screen = DefaultScreen(display);
    root = RootWindow(display, screen);
    XSelectInput(display, root, PropertyChangeMask);
    XParseColor(display, DefaultColormap(display, screen), "#1c2638", &color);
    XAllocColor(display, DefaultColormap(display, screen), &color);
    attributes.background_pixel = color.pixel;
    window = XCreateWindow(display, root, 0, 0, WIDTH, HEIGHT, 0, CopyFromParent, InputOutput,
                           CopyFromParent, CWBackPixel, &attributes);
    dock = XInternAtom(display, "_NET_WM_WINDOW_TYPE_DOCK", False);
    XChangeProperty(display, window, XInternAtom(display, "_NET_WM_WINDOW_TYPE", False), XA_ATOM, 32,
                    PropModeReplace, (unsigned char *)&dock, 1);
    XStoreName(display, window, "panel");
    XMapWindow(display, window);
    XSync(display, False);
    if (fork() == 0) {
        close(ConnectionNumber(display));
        execl("/usr/bin/matchbox-window-manager", "matchbox-window-manager", "-theme", "plankton",
              "-use_titlebar", "yes", "-use_desktop_mode", "plain", "-use_lowlight", "no",
              "-use_cursor", "no", "-use_dialog_mode", "static", "-use_super_modal", "yes", (char *)NULL);
        _exit(127);
    }

    list = XInternAtom(display, "_NET_CLIENT_LIST", False);
    if (fork() > 0)
        return 0; /* X is ready: init goes on, and the child watches */
    inputs[0].fd = ConnectionNumber(display);
    inputs[1].fd = open("/dev/input/event0", O_RDONLY | O_NONBLOCK);
    inputs[0].events = inputs[1].events = POLLIN;
    for (;;) {
        while (XPending(display)) {
            XNextEvent(display, &event);
            /* The strip itself can be in the list. */
            if (!shown && event.type == PropertyNotify && event.xproperty.atom == list &&
                count_windows(display, list) > 1) {
                shown = 1;
                /* The application starts in full screen. It has the focus a
                 * moment after it is in the list. */
                usleep(1000000);
                XTestFakeKeyEvent(display, KEY_F6 + 8, True, CurrentTime);
                XTestFakeKeyEvent(display, KEY_F6 + 8, False, CurrentTime);
                XFlush(display);
                say("@app\n");
            }
        }
        poll(inputs, 2, -1);
        if (inputs[1].revents)
            send_keys(display, inputs[1].fd);
    }
}

void _start(void)
{
    _exit(run());
}
