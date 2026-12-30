/*
 * tailscale-status -- a Tailscale indicator for the status bar of Diablo.
 *
 * Two icons: connected, and not connected. A tap says why, or gives the
 * Tailscale address.
 *
 * This runs INSIDE hildon-desktop, so it must never wait: a call that blocks
 * freezes the whole desktop, and a crash restarts it. The socket is therefore
 * non-blocking, the main loop does the reading, and there is a time limit.
 *
 * It asks tailscaled itself, over its Unix socket. The `tailscale` command
 * gives the same answer, but starts a 21 MB program for each question.
 * tailscaled lets its own user read the status, and the desktop is the same
 * user ("user").
 */
#include <errno.h>
#include <fcntl.h>
#include <string.h>
#include <sys/socket.h>
#include <sys/un.h>
#include <unistd.h>

#include <gtk/gtk.h>
#include <libhildondesktop/hildon-desktop-plugin.h>
#include <libhildondesktop/statusbar-item.h>

/* From hildon/hildon-banner.h, which needs the headers of X11 too. */
GtkWidget *hildon_banner_show_information (GtkWidget *widget,
                                           const gchar *icon_name,
                                           const gchar *text);

#ifndef SOCKET_PATH
#define SOCKET_PATH "/home/user/tailscale/sock"
#endif
#ifndef ICON_DIR
#define ICON_DIR "/opt/n810-modern/share/tailscale-status"
#endif

#define POLL_MS (10 * 1000)   /* from one answer to the next question */
#define TIMEOUT_MS (8 * 1000) /* tailscaled is slow when the tablet is busy */
#define MAX_ANSWER (64 * 1024)

/* HTTP/1.0, so that the answer is not chunked and ends when the socket closes.
 * peers=0 keeps it at about 1 KB. */
#define REQUEST "GET /localapi/v0/status?peers=0 HTTP/1.0\r\n" \
                "Host: local-tailscaled.sock\r\n\r\n"

typedef struct {
  StatusbarItem parent;
  GtkWidget *image;
  GdkPixbuf *on, *off;
  gchar *text;      /* what a tap shows */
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
show (TsStatus *s, gboolean connected, const gchar *text)
{
  if (s->watch) g_source_remove (s->watch);
  if (s->timer) g_source_remove (s->timer);
  if (s->fd >= 0) close (s->fd);
  s->watch = 0;
  s->fd = -1;

  if (!s->text || strcmp (s->text, text))
    {
      g_free (s->text);
      s->text = g_strdup (text);
      gtk_image_set_from_pixbuf (GTK_IMAGE (s->image), connected ? s->on : s->off);
    }
  s->timer = g_timeout_add (POLL_MS, ask, s);
}

/* tailscaled indents its JSON and always writes the fields in the same order,
 * and Diablo has no JSON library, so this looks for the text. "Online" of this
 * machine is the first one after "Self". It is false when tailscaled runs but
 * has lost its connection, for example without WiFi. */
static void
read_answer (TsStatus *s)
{
  const gchar *a = s->answer->str, *self, *online, *ip, *end;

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
          show (s, TRUE, text);
          g_free (text);
          g_free (address);
        }
      else
        show (s, FALSE, "Tailscale: not connected\nNo connection to the network");
    }
  else if (strstr (a, "\"BackendState\": \"NeedsLogin\""))
    show (s, FALSE, "Tailscale: not connected\nIt needs a login");
  else if (strstr (a, "\"BackendState\": \"NeedsMachineAuth\""))
    show (s, FALSE, "Tailscale: not connected\nAn administrator must approve this device");
  else if (strstr (a, "\"BackendState\": \"Stopped\""))
    show (s, FALSE, "Tailscale: not connected\nIt is turned off");
  else if (strstr (a, "\"BackendState\": "))
    show (s, FALSE, "Tailscale: not connected\nIt is starting");
  else
    show (s, FALSE, "Tailscale: not connected\nIts answer is not clear");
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
  show (s, FALSE, "Tailscale: not connected\nIt does not answer");
  return FALSE;
}

static gboolean
ask (gpointer data)
{
  TsStatus *s = data;
  struct sockaddr_un sa;
  GIOChannel *channel;

  s->timer = 0;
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
      show (s, FALSE, "Tailscale: not connected\nIt is not running");
      return FALSE;
    }

  channel = g_io_channel_unix_new (s->fd);
  s->watch = g_io_add_watch (channel, G_IO_IN | G_IO_HUP | G_IO_ERR, readable, s);
  g_io_channel_unref (channel);
  s->timer = g_timeout_add (TIMEOUT_MS, too_late, s);
  return FALSE;
}

static void
clicked (GtkButton *button, gpointer data)
{
  TsStatus *s = data;

  hildon_banner_show_information (GTK_WIDGET (button), NULL, s->text);
}

static void
ts_status_init (GTypeInstance *instance, gpointer class)
{
  TsStatus *s = (TsStatus *) instance;
  GtkWidget *button = gtk_button_new ();

  (void) class;
  s->fd = -1;
  s->answer = g_string_new (NULL);
  s->on = gdk_pixbuf_new_from_file (ICON_DIR "/connected.png", NULL);
  s->off = gdk_pixbuf_new_from_file (ICON_DIR "/disconnected.png", NULL);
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

  if (s->watch) g_source_remove (s->watch);
  if (s->timer) g_source_remove (s->timer);
  if (s->fd >= 0) close (s->fd);
  if (s->on) g_object_unref (s->on);
  if (s->off) g_object_unref (s->off);
  g_string_free (s->answer, TRUE);
  g_free (s->text);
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
