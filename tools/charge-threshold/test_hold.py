"""Self-check for the charge hold, against a fake battery. Run: python3 test_hold.py"""
import importlib.machinery, importlib.util, json, os, tempfile
here = os.path.dirname(os.path.abspath(__file__))
loader = importlib.machinery.SourceFileLoader("charged", os.path.join(here, "y700-charged"))
d = importlib.util.module_from_spec(importlib.util.spec_from_loader("charged", loader)); loader.exec_module(d)
root = tempfile.mkdtemp(); bat = os.path.join(root, "qcom-battmgr-bat"); os.mkdir(bat)
d.POWER_SUPPLY_ROOT, d.BAT, d.CONFIG_DIR = root, bat, root
d.CONFIG_PATH = os.path.join(root, "config.json"); d.mirror_hwdb = lambda *a: None
def put(n, v): open(os.path.join(bat, n), "w").write(str(v))
def lim(): return d._read_int(os.path.join(bat, "constant_charge_current"))
def cfg(**k): json.dump({"bypass": False, "protection": True, "threshold": 80, **k}, open(d.CONFIG_PATH, "w"))
def fresh():
    d._hold = None
    for n, v in dict(constant_charge_current=6500000, constant_charge_current_max=13000000,
                     charge_control_end_threshold=80, charge_control_start_threshold=70).items(): put(n, v)
def at(*caps):
    out = []
    for c in caps: put("capacity", c); d.reconcile(); out.append(lim() != 0)
    return out
cfg(); fresh(); assert at(60, 75, 79, 80, 81, 79, 71, 70, 75, 80) == [1, 1, 1, 0, 0, 0, 0, 1, 1, 0]
fresh(); assert at(99) == [0]                              # boots above the limit
fresh(); assert at(75, 70) == [0, 1]                       # boots in between
fresh(); at(90); d.release_hold(); assert lim() == 13000000  # clean stop re-enables charging
fresh(); at(90); put("constant_charge_current", 6500000); assert at(90) == [0]  # replug reset is healed
fresh(); at(90); cfg(protection=False); assert at(90) == [1]
cfg(bypass=True); fresh(); assert at(40) == [0]
cfg(bypass=True, protection=False); fresh(); assert at(40) == [0]; d.release_hold(); assert lim() == 0
cfg(); fresh(); put("capacity", 90); d.apply_config(d.load_config()); assert lim() == 0  # startup path
os.remove(os.path.join(bat, "capacity")); d.reconcile(); assert lim() != 0               # unknown level: charge
print("ok")
