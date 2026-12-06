// LD_PRELOAD для iio-sensor-proxy 3.9 (Xiaomi Pad 6).
// Служба ищет датчики только после того, как займёт имя net.hadess.SensorProxy,
// а SSC-акселерометр открывается на 0,1–1 с позже — и об этом служба никому не
// сообщает (PropertiesChanged для HasAccelerometer не шлётся). Клиенты (mutter)
// спрашивают GetAll в момент появления имени, получают HasAccelerometer=false,
// и в GNOME пропадает «Автоповорот».
// Здесь: после занятия имени раз в секунду спрашиваем у самой службы
// HasAccelerometer (до PIPA_IIO_WAIT_S, по умолчанию 180 с). Как только он
// есть (после рестарта ~0,1 с, при загрузке 25–45 с), служба один раз
// отпускает имя и сразу занимает снова. Клиенты видят «служба
// появилась» и перечитывают свойства — уже с найденным акселерометром.
// Юнит должен быть Type=simple: при Type=dbus потеря имени для systemd = выход.
#define _GNU_SOURCE
#include <gio/gio.h>
#include <dlfcn.h>
#include <stdlib.h>

#define FAKE_ID 0x7a11u

typedef guint (*own_fn)(GBusType, const gchar *, GBusNameOwnerFlags,
                        GBusAcquiredCallback, GBusNameAcquiredCallback,
                        GBusNameLostCallback, gpointer, GDestroyNotify);
typedef void (*unown_fn)(guint);

static struct {
    gchar *name;
    GBusNameOwnerFlags flags;
    GBusNameAcquiredCallback acq_cb;
    gpointer data;
    GDBusConnection *conn;
    guint real_id;
    gboolean done;
} d;

static guint polls;

static void reannounce(void) {
    unown_fn unown = (unown_fn) dlsym(RTLD_NEXT, "g_bus_unown_name");
    if (!d.conn || !d.real_id)
        return;
    unown(d.real_id);
    d.real_id = g_bus_own_name_on_connection(d.conn, d.name, d.flags,
                                             NULL, NULL, NULL, NULL);
    g_message("pipa: акселерометр найден позже старта, имя %s перезанято", d.name);
}

static gboolean poll_accel(gpointer unused);

static void got_prop(GObject *src, GAsyncResult *res, gpointer unused) {
    GVariant *r = g_dbus_connection_call_finish(G_DBUS_CONNECTION(src), res, NULL);
    gboolean has = FALSE;
    if (r) {
        GVariant *v = NULL;
        g_variant_get(r, "(v)", &v);
        has = g_variant_get_boolean(v);
        g_variant_unref(v);
        g_variant_unref(r);
    }
    // Перезанимаем всегда, как только датчик есть: даже если первый опрос уже
    // видит true, клиенты могли спросить раньше и получить false.
    if (has) {
        reannounce();
        return;
    }
    const char *env = getenv("PIPA_IIO_WAIT_S");
    guint max = env ? (guint) atoi(env) : 180;
    if (++polls < max)
        g_timeout_add(1000, poll_accel, NULL);
}

static gboolean poll_accel(gpointer unused) {
    g_dbus_connection_call(d.conn, g_dbus_connection_get_unique_name(d.conn),
                           "/net/hadess/SensorProxy", "org.freedesktop.DBus.Properties", "Get",
                           g_variant_new("(ss)", "net.hadess.SensorProxy", "HasAccelerometer"),
                           G_VARIANT_TYPE("(v)"), G_DBUS_CALL_FLAGS_NONE, 2000, NULL,
                           got_prop, NULL);
    return G_SOURCE_REMOVE;
}

static void acquired_wrap(GDBusConnection *c, const gchar *name, gpointer data) {
    if (d.acq_cb)
        d.acq_cb(c, name, data);
    if (!d.done) {
        d.done = TRUE;
        d.conn = g_object_ref(c);
        g_idle_add(poll_accel, NULL);
    }
}

guint g_bus_own_name(GBusType type, const gchar *name, GBusNameOwnerFlags flags,
                     GBusAcquiredCallback bus_cb, GBusNameAcquiredCallback acq_cb,
                     GBusNameLostCallback lost_cb, gpointer data, GDestroyNotify destroy) {
    own_fn real = (own_fn) dlsym(RTLD_NEXT, "g_bus_own_name");
    if (d.name)   // второй и дальше вызовы — как есть
        return real(type, name, flags, bus_cb, acq_cb, lost_cb, data, destroy);
    d.name = g_strdup(name);
    d.flags = flags;
    d.acq_cb = acq_cb;
    d.data = data;
    // name_lost не пробрасываем: служба на нём выходит, а при перезанятии имя
    // на мгновение теряется намеренно.
    d.real_id = real(type, name, flags, bus_cb, acquired_wrap, NULL, data, destroy);
    return FAKE_ID;
}

void g_bus_unown_name(guint id) {
    unown_fn real = (unown_fn) dlsym(RTLD_NEXT, "g_bus_unown_name");
    if (id == FAKE_ID) {
        if (d.real_id) real(d.real_id);
        d.real_id = 0;
        return;
    }
    real(id);
}
