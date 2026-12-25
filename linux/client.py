import json

NAME = "org.dellcontrol.Fans"
PATH = "/org/dellcontrol/Fans"
KEYS = ("level", "rpm", "curve", "level_curve", "seconds")


def request(method, data=None):
    try:
        import dbus
    except ImportError as exc:
        raise RuntimeError("Install python-dbus for background sessions.") from exc
    try:
        bus = dbus.SystemBus(private=True)
        try:
            proxy = bus.get_object(NAME, PATH, introspect=False)
            call = proxy.get_dbus_method(method, NAME)
            args = () if data is None else (dbus.String(json.dumps(data)),)
            return json.loads(str(call(*args, timeout=120)))
        finally:
            bus.close()
    except dbus.DBusException as exc:
        raise RuntimeError(exc.get_dbus_message()) from exc
