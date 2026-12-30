/*
 * tailscale-status -- a Tailscale indicator for the status bar of Diablo.
 *
 * Three icons: connected, busy (it starts or stops), and not connected. A tap opens a menu that says why, or
 * gives the Tailscale address, and that starts or stops tailscaled, or logs in.
 *
 * This runs INSIDE hildon-desktop, so it must never wait: a call that blocks
 * freezes the whole desktop, and a crash restarts it. The socket is therefore
 * non-blocking, the main loop does the reading, and there is a time limit.
 *
 * It asks tailscaled itself, over its Unix socket. The `tailscale` command
 * gives the same answer, but starts a 21 MB program for each question.
 * tailscaled lets its own user read the status, and the desktop is the same
 * user ("user"). For the same reason, Start and Stop need no root: tailscaled
 * runs with userspace networking.
 */
#include <errno.h>
#include <fcntl.h>
#include <signal.h>
#include <string.h>
#include <sys/resource.h>
#include <sys/socket.h>
#include <sys/stat.h>
#include <sys/syscall.h>
#include <sys/un.h>
#include <unistd.h>

#include <gtk/gtk.h>
#include <libhildondesktop/hildon-desktop-plugin.h>
#include <libhildondesktop/statusbar-item.h>

/* From hildon/hildon-banner.h, which needs the headers of X11 too. */
GtkWidget *hildon_banner_show_information (GtkWidget *widget,
                                           const gchar *icon_name,
                                           const gchar *text);

/* The programs come with the package. The login is in the home folder: it
 * belongs to the user, and an update or a removal must not touch it. */
#define BIN_DIR "/opt/n810-modern/bin"
#define DATA_DIR "/home/user/tailscale"
#define SOCKET_PATH DATA_DIR "/sock"
#ifndef ICON_DIR
#define ICON_DIR "/opt/n810-modern/share/tailscale-status"
#endif

#define POLL_MS (10 * 1000)   /* from one answer to the next question */
#define SOON_MS (2 * 1000)    /* the same, after Start or Stop */
#define START_TRIES 45        /* so a start has 90 seconds */
#define TIMEOUT_MS (8 * 1000) /* tailscaled is slow when the tablet is busy */
#define MAX_ANSWER (64 * 1024)

/* HTTP/1.0, so that the answer is not chunked and ends when the socket closes.
 * peers=0 keeps it at about 1 KB. */
#define REQUEST "GET /localapi/v0/status?peers=0 HTTP/1.0\r\n" \
                "Host: local-tailscaled.sock\r\n\r\n"

typedef enum { OFF, BUSY, ON } State;

typedef struct {
  StatusbarItem parent;
  GtkWidget *image;
  GdkPixbuf *icon[3]; /* one for each State */
  gchar *text;      /* what a tap shows */
  GtkWidget *menu;
  pid_t pid;        /* of the tailscaled that has the socket, or 0 */
  int starting;     /* questions left before a start has taken too long */
  gboolean no_login;
  gchar *url;       /* where to log in, or NULL */
  gboolean ask_url; /* the user wants to log in: show the address when it comes */
  GtkWidget *note;
  GString *answer;
  int fd;           /* -1 when no question is open */
  guint watch, timer;
} TsStatus;

typedef struct {
  StatusbarItemClass parent;
} TsStatusClass;

static GObjectClass *parent_class;

static gboolean ask (gpointer data);

/* The state goes to the screen, and the next question gets its time. */
static void
show (TsStatus *s, State state, const gchar *text)
{
  if (state == ON)
    {
      s->starting = 0;
      s->ask_url = FALSE;
      if (s->note)
        gtk_widget_destroy (s->note);
    }
  else if (s->starting > 0)
    s->starting--;
  if (s->watch) g_source_remove (s->watch);
  if (s->timer) g_source_remove (s->timer);
  if (s->fd >= 0) close (s->fd);
  s->watch = 0;
  s->fd = -1;

  if (!s->text || strcmp (s->text, text))
    {
      g_free (s->text);
      s->text = g_strdup (text);
      gtk_image_set_from_pixbuf (GTK_IMAGE (s->image), s->icon[state]);
    }
  s->timer = g_timeout_add (s->starting ? SOON_MS : POLL_MS, ask, s);
}

/* The browser of Diablo cannot open the login page, so the user does that on
 * another device. This returns at once: gtk_dialog_run would not. */
static void
show_note (TsStatus *s)
{
  if (s->note)
    gtk_widget_destroy (s->note);
  s->note = gtk_message_dialog_new (NULL, 0, GTK_MESSAGE_INFO, GTK_BUTTONS_CLOSE,
                                    "To log in, open this address on a phone or "
                                    "a computer:\n\n%s", s->url);
  g_signal_connect (s->note, "destroy", G_CALLBACK (gtk_widget_destroyed), &s->note);
  g_signal_connect (s->note, "response", G_CALLBACK (gtk_widget_destroy), NULL);
  gtk_widget_show_all (s->note);
}

static void
forget_login (TsStatus *s)
{
  s->no_login = FALSE;
  g_free (s->url);
  s->url = NULL;
}

/* tailscaled has no login. It has an address for it once somebody asked. */
static void
read_login (TsStatus *s)
{
  const gchar *url = strstr (s->answer->str, "\"AuthURL\": \"https://"), *end;

  s->no_login = TRUE;
  url = url ? url + strlen ("\"AuthURL\": \"https://") : NULL;
  end = url ? strchr (url, '"') : NULL;
  if (end)
    s->url = g_strndup (url, end - url);
  if (s->url && s->ask_url)
    {
      s->ask_url = FALSE;
      s->starting = START_TRIES;
      show_note (s);
    }
  if (s->url)
    show (s, BUSY, "Tailscale: waiting for your login");
  else if (s->ask_url && s->starting)
    show (s, BUSY, "Tailscale: getting the login address");
  else
    show (s, OFF, "Tailscale: not connected\nIt needs a login");
}

/* tailscaled indents its JSON and always writes the fields in the same order,
 * and Diablo has no JSON library, so this looks for the text. "Online" of this
 * machine is the first one after "Self". It is false when tailscaled runs but
 * has lost its connection, for example without WiFi. */
static void
read_answer (TsStatus *s)
{
  const gchar *a = s->answer->str, *self, *online, *ip, *end;

  forget_login (s);
  if (strstr (a, "\"BackendState\": \"Running\""))
    {
      self = strstr (a, "\"Self\": {");
      online = self ? strstr (self, "\"Online\": ") : NULL;
      if (online && g_str_has_prefix (online, "\"Online\": true"))
        {
          gchar *address = NULL, *text;
          ip = strstr (a, "\"TailscaleIPs\": [");
          ip = ip && ip < self ? strchr (ip, '[') : NULL;
          ip = ip ? strchr (ip, '"') : NULL;
          end = ip ? strchr (ip + 1, '"') : NULL;
          if (end && end < self)
            address = g_strndup (ip + 1, end - ip - 1);
          text = address ? g_strdup_printf ("Tailscale: connected\n%s", address)
                         : g_strdup ("Tailscale: connected");
          show (s, ON, text);
          g_free (text);
          g_free (address);
        }
      else
        show (s, s->starting ? BUSY : OFF,
              s->starting ? "Tailscale: connecting"
                          : "Tailscale: not connected\nNo connection to the network");
    }
  else if (strstr (a, "\"BackendState\": \"NeedsLogin\""))
    read_login (s);
  else if (strstr (a, "\"BackendState\": \"NeedsMachineAuth\""))
    show (s, OFF, "Tailscale: not connected\nAn administrator must approve this device");
  else if (strstr (a, "\"BackendState\": \"Stopped\""))
    show (s, OFF, "Tailscale: not connected\nIt is turned off");
  else if (strstr (a, "\"BackendState\": "))
    show (s, BUSY, "Tailscale: connecting");
  else
    show (s, OFF, "Tailscale: not connected\nIts answer is not clear");
}

static gboolean
readable (GIOChannel *channel, GIOCondition condition, gpointer data)
{
  TsStatus *s = data;
  gchar buf[2048];
  ssize_t n = read (s->fd, buf, sizeof buf);

  (void) channel;
  (void) condition;
  if (n < 0 && (errno == EAGAIN || errno == EINTR))
    return TRUE;
  if (n > 0 && s->answer->len + n <= MAX_ANSWER)
    {
      g_string_append_len (s->answer, buf, n);
      return TRUE;
    }
  s->watch = 0; /* FALSE removes this source */
  read_answer (s);
  return FALSE;
}

static gboolean
too_late (gpointer data)
{
  TsStatus *s = data;

  s->timer = 0;
  show (s, s->starting ? BUSY : OFF,
        s->starting ? "Tailscale: starting"
                    : "Tailscale: not connected\nIt does not answer");
  return FALSE;
}

static gboolean
ask (gpointer data)
{
  TsStatus *s = data;
  struct sockaddr_un sa;
  struct ucred owner;
  socklen_t size = sizeof owner;
  GIOChannel *channel;

  s->timer = 0;
  s->pid = 0;
  g_string_truncate (s->answer, 0);
  memset (&sa, 0, sizeof sa);
  sa.sun_family = AF_UNIX;
  g_strlcpy (sa.sun_path, SOCKET_PATH, sizeof sa.sun_path);

  s->fd = socket (AF_UNIX, SOCK_STREAM, 0);
  if (s->fd < 0
      || fcntl (s->fd, F_SETFD, FD_CLOEXEC) < 0
      || fcntl (s->fd, F_SETFL, O_NONBLOCK) < 0
      || connect (s->fd, (struct sockaddr *) &sa, sizeof sa) < 0
      || send (s->fd, REQUEST, sizeof REQUEST - 1, MSG_NOSIGNAL)
           != (ssize_t) sizeof REQUEST - 1)
    {
      forget_login (s);
      show (s, s->starting ? BUSY : OFF,
            s->starting ? "Tailscale: starting"
                        : "Tailscale: not connected\nIt is not running");
      return FALSE;
    }
  /* The kernel knows which process listens, so Stop needs no file with a pid. */
  if (getsockopt (s->fd, SOL_SOCKET, SO_PEERCRED, &owner, &size) == 0)
    s->pid = owner.pid;

  channel = g_io_channel_unix_new (s->fd);
  s->watch = g_io_add_watch (channel, G_IO_IN | G_IO_HUP | G_IO_ERR, readable, s);
  g_io_channel_unref (channel);
  s->timer = g_timeout_add (TIMEOUT_MS, too_late, s);
  return FALSE;
}

/* In the new process. tailscaled must not end with the desktop, and must not
 * have its high priority. */
static void
new_session (gpointer data)
{
  (void) data;
  setsid ();
  setpriority (PRIO_PROCESS, 0, 0);
}

/* Ask again in a moment, and not after the usual time. */
static void
ask_soon (TsStatus *s, const gchar *text)
{
  show (s, BUSY, text);
  g_source_remove (s->timer);
  s->timer = g_timeout_add (SOON_MS, ask, s);
}

static gboolean
run (TsStatus *s, gchar **argv)
{
  if (g_spawn_async (DATA_DIR, argv, NULL,
                     G_SPAWN_STDOUT_TO_DEV_NULL | G_SPAWN_STDERR_TO_DEV_NULL,
                     new_session, NULL, NULL, NULL))
    {
      s->starting = START_TRIES;
      return TRUE;
    }
  hildon_banner_show_information (GTK_WIDGET (s), NULL, "Tailscale did not start");
  return FALSE;
}

static void
start (GtkMenuItem *item, gpointer data)
{
  TsStatus *s = data;
  gchar *argv[] = {
    BIN_DIR "/tailscaled",
    "--tun=userspace-networking",
    "--socks5-server=127.0.0.1:1055",
    "--socket=" SOCKET_PATH,
    "--statedir=" DATA_DIR "/state",
    "--port=0",
    "--no-logs-no-support", /* sends no logs to Tailscale */
    NULL
  };

  (void) item;
  /* Without epoll_pwait, Go hangs or stops at once. Only the kernel of
   * n810-modern has it, and after a restart another one can run. */
  if (syscall (346, -1, NULL, 0, 0, NULL, 0) < 0 && errno == ENOSYS)
    {
      hildon_banner_show_information (GTK_WIDGET (s), NULL,
                                      "Tailscale needs the kernel of n810-modern");
      return;
    }
  mkdir (DATA_DIR, 0700);
  if (run (s, argv))
    ask_soon (s, "Tailscale: starting");
}

/* The safe choices: nobody on the tailnet can open a connection to the tablet,
 * and its DNS and routes stay as they are. The `tailscale` command stops after
 * 5 minutes, to free its memory. The address stays good. */
static void
login (GtkMenuItem *item, gpointer data)
{
  TsStatus *s = data;
  gchar *argv[] = {
    BIN_DIR "/tailscale",
    "--socket=" SOCKET_PATH,
    "up",
    "--reset",
    "--shields-up",
    "--accept-dns=false",
    "--accept-routes=false",
    "--timeout=5m",
    NULL
  };

  (void) item;
  if (s->url)
    show_note (s);
  else if (run (s, argv))
    {
      s->ask_url = TRUE;
      ask_soon (s, "Tailscale: getting the login address");
    }
}

static void
stop (GtkMenuItem *item, gpointer data)
{
  TsStatus *s = data;

  (void) item;
  if (s->pid > 1 && kill (s->pid, SIGTERM) < 0 && errno != ESRCH)
    hildon_banner_show_information (GTK_WIDGET (s), NULL,
                                    "Tailscale did not stop");
  else
    {
      s->starting = 0;
      ask_soon (s, "Tailscale: stopping");
    }
}

/* Below the icon, so that the icon stays visible. */
static void
below (GtkMenu *menu, gint *x, gint *y, gboolean *push_in, gpointer data)
{
  GtkWidget *button = data;

  (void) menu;
  gdk_window_get_origin (button->window, x, y);
  *x += button->allocation.x;
  *y += button->allocation.y + button->allocation.height;
  *push_in = TRUE;
}

static void
clicked (GtkButton *button, gpointer data)
{
  TsStatus *s = data;
  GtkWidget *item;

  if (s->menu)
    gtk_widget_destroy (s->menu);
  s->menu = gtk_menu_new ();
  g_signal_connect (s->menu, "destroy", G_CALLBACK (gtk_widget_destroyed), &s->menu);

  item = gtk_menu_item_new_with_label (s->text);
  gtk_widget_set_sensitive (item, FALSE);
  /* It is text to read, so not in the pale color of an item that is off. */
  gtk_widget_modify_fg (GTK_BIN (item)->child, GTK_STATE_INSENSITIVE,
                        &GTK_WIDGET (s)->style->black);
  gtk_menu_shell_append (GTK_MENU_SHELL (s->menu), item);
  gtk_menu_shell_append (GTK_MENU_SHELL (s->menu), gtk_separator_menu_item_new ());

  item = gtk_menu_item_new_with_label (s->pid ? "Stop Tailscale" : "Start Tailscale");
  gtk_widget_set_sensitive (item, s->pid || !s->starting);
  g_signal_connect (item, "activate", G_CALLBACK (s->pid ? stop : start), s);
  gtk_menu_shell_append (GTK_MENU_SHELL (s->menu), item);

  if (s->no_login)
    {
      item = gtk_menu_item_new_with_label (s->url ? "Show the login address" : "Log in");
      gtk_widget_set_sensitive (item, s->url || !s->ask_url || !s->starting);
      g_signal_connect (item, "activate", G_CALLBACK (login), s);
      gtk_menu_shell_insert (GTK_MENU_SHELL (s->menu), item, 2);
    }

  gtk_widget_show_all (s->menu);
  gtk_menu_popup (GTK_MENU (s->menu), NULL, NULL, below, button, 0,
                  gtk_get_current_event_time ());
}

static void
ts_status_init (GTypeInstance *instance, gpointer class)
{
  TsStatus *s = (TsStatus *) instance;
  GtkWidget *button = gtk_button_new ();

  (void) class;
  s->fd = -1;
  s->answer = g_string_new (NULL);
  s->icon[ON] = gdk_pixbuf_new_from_file (ICON_DIR "/connected.png", NULL);
  s->icon[BUSY] = gdk_pixbuf_new_from_file (ICON_DIR "/busy.png", NULL);
  s->icon[OFF] = gdk_pixbuf_new_from_file (ICON_DIR "/disconnected.png", NULL);
  s->image = gtk_image_new ();
  gtk_container_add (GTK_CONTAINER (button), s->image);
  gtk_container_add (GTK_CONTAINER (s), button);
  g_signal_connect (button, "clicked", G_CALLBACK (clicked), s);
  gtk_widget_show_all (button);
  ask (s);
}

static void
ts_status_finalize (GObject *object)
{
  TsStatus *s = (TsStatus *) object;
  int i;

  if (s->watch) g_source_remove (s->watch);
  if (s->timer) g_source_remove (s->timer);
  if (s->fd >= 0) close (s->fd);
  if (s->menu) gtk_widget_destroy (s->menu);
  if (s->note) gtk_widget_destroy (s->note);
  for (i = 0; i < 3; i++)
    if (s->icon[i]) g_object_unref (s->icon[i]);
  g_string_free (s->answer, TRUE);
  g_free (s->text);
  g_free (s->url);
  parent_class->finalize (object);
}

static void
ts_status_class_init (gpointer class, gpointer data)
{
  (void) data;
  parent_class = g_type_class_peek_parent (class);
  G_OBJECT_CLASS (class)->finalize = ts_status_finalize;
}

/* Diablo has glib 2.12, and G_DEFINE_DYNAMIC_TYPE came in 2.14. */
static GType
ts_status_register_type (GTypeModule *module)
{
  static const GTypeInfo info = {
    .class_size = sizeof (TsStatusClass),
    .class_init = ts_status_class_init,
    .instance_size = sizeof (TsStatus),
    .instance_init = ts_status_init,
  };

  return g_type_module_register_type (module, STATUSBAR_TYPE_ITEM,
                                      "TailscaleStatusItem", &info, 0);
}

HILDON_DESKTOP_PLUGIN_SYMBOLS (ts_status)
