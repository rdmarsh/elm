#!/usr/bin/env python3
"""elm-threshold-whatif: how many alerts would a lower threshold have raised?

Replays one datapoint's raw polls, for every instance on the devices in a
group, against other thresholds (default 80, 85 and 90), and counts alert
episodes, not points: an episode starts once the value meets the threshold
for the trigger count of polls in a row, and ends once it has not met it for
the clear count of polls in a row. There is no separate clear level.

LM's trigger and clear intervals count polls after the first: an interval of
N asks for N + 1 polls in a row, so 0 is the first poll (checked against
LM's own alerts on the test portal, 2026-12-07: 0/0 matched 125 of 125 alerts
as 1 and 1 poll, and 2/0 matched 91% as 3 and 1, against 33% as 2 and 1).

The trigger and clear intervals, and the comparison (> or >= ...), are the ones
that apply to each instance, taken in LM's order: the instance, its instance
group, the device's DataSource, the nearest device group, the DataSource
default (DeviceDatasourceInstanceAlertSettingListOfDSI, one call per instance). An instance with
alerting disabled, or with no threshold at all, is left out and counted.

No Data polls neither trigger nor clear by default: the state holds and the
counts in a row carry on. --nodata-breaks makes one end an episode and reset
the counts instead.

Each total is given twice: every episode, and only those that did not start
inside an SDT that covers the instance (its device, a group the device is in
or above, the device's DataSource, the instance or its instance group).

Validation: the current threshold of each instance is replayed too and set
against LM's real alerts for the same instances and period (AlertList,
cleared and open). Overlapping LM alerts on one instance (one per severity)
are merged into one episode; back-to-back ones are not. Matched, missed (LM alerted, the replay did not)
and extra (the replay alerted, LM did not) are reported. The other numbers
are only as good as this match, and the report says so when it is poor.

Episodes are counted when they start inside the period, from 00:00 on --start
to the end of --end, Australia/Sydney. A day of polls before --start is
replayed as well, so an episode already open when the period starts is not
counted again.

How: per device, DeviceDatasourceList and DeviceInstanceList for the
DataSource, each instance's alert settings, its SDT history, then DeviceDatasourceDataById
with --datapoints for the one datapoint, over windows small enough to stay
under LM's 500-row page (elm does not follow nextPageParams). A window that
comes back cut short (nextPageParams set) is split in two and fetched again,
and later windows on that device stay at the smaller size. Then AlertList for
the device, cleared and open. All calls are GETs.

Output: Markdown on stdout; a CSV per device and instance (counts and names,
no values) in tools/out/, which git ignores; progress and errors on stderr.

Examples:
  elm-threshold-whatif.py -p portal01 --datasource VMware_vCenter_VM_Performance \\
      --datapoint CpuUsagePercent --group 'Customers/Acme/VMware' --subgroups \\
      --start 2026-11-01 --end 2026-11-30
  elm-threshold-whatif.py ... --device esx01 --thresholds 85 90   # one device

Requires: elm
"""

import argparse
import bisect
import collections
import concurrent.futures
import csv
import datetime
import json
import math
import operator
import pathlib
import re
import subprocess
import sys
import threading
import time
import zoneinfo

PAGE = 1000          # rows per page of a list call
DATA_PAGE = 500      # rows per page of a data call (LM's limit)
FILL = 0.8           # aim a data window at this share of DATA_PAGE (poll times jitter)
WARMUP = 86400       # seconds of polls replayed before --start
TZ = zoneinfo.ZoneInfo("Australia/Sydney")
OUT = pathlib.Path(__file__).resolve().parent / "out"
TARGET = []          # ["--profile", P] or ["--config", PATH]
CALLS = collections.Counter()
LOCK = threading.Lock()

OPS = {">": operator.gt, ">=": operator.ge, "<": operator.lt, "<=": operator.le,
       "=": operator.eq, "==": operator.eq, "!=": operator.ne}
# |> |>= ... compare the absolute value: confirmed by the user (2026-12-07), not found in LM's docs,
# and not testable on the test portal (no value there goes past the negative threshold)
OPS.update({"|" + k: (lambda f: lambda v, t: f(abs(v), t))(f) for k, f in list(OPS.items())})


class ElmError(Exception):
    pass


def err(*args, **kw):
    print(*args, file=sys.stderr, **kw)


# --- elm --------------------------------------------------------------------

def elm(key, *args):
    """Rows of `elm -f json ARGS`, retrying a 429 with a growing wait."""
    cmd = ["elm", *TARGET, "-f", "json", *args]
    for attempt in range(6):
        with LOCK:
            CALLS[key] += 1
        out = subprocess.run(cmd, capture_output=True, text=True)
        try:
            return json.loads(out.stdout)[key]
        except (ValueError, KeyError):
            pass
        if "no data found" in out.stderr:
            return []
        if "429" not in out.stderr:
            break
        time.sleep(5 * 2 ** attempt)
    said = (out.stderr.strip().splitlines() or ["no output"])[-1]
    raise ElmError(f"{' '.join(args[:4])}: {said}")


def every(key, *args):
    """All rows, PAGE at a time."""
    rows, offset = [], 0
    while True:
        page = elm(key, *args, "-s", str(PAGE), "-o", str(offset))
        rows += page
        if len(page) < PAGE:
            return rows
        offset += PAGE


def first_match(key, command, filters, fields):
    """The rows of the first filter that matches anything."""
    for f in filters:
        rows = elm(key, command, "-F", f, "-f", fields, "-s", "50")
        if rows:
            return rows
    return []


# --- pure logic (unit tested) -----------------------------------------------

def no_data(x):
    return x is None or isinstance(x, str) or (isinstance(x, float) and math.isnan(x))


def parse_expr(expr):
    """'>= 80 90 95' -> ('>=', [80.0, 90.0, 95.0]); '|> 0.1' -> ('|>', [0.1]) (abs of the value);
    None if there is no usable threshold."""
    m = re.fullmatch(r"\s*(\|?(?:>=|<=|==|!=|>|<|=))\s*(.*?)\s*", expr or "")
    if not m:
        return None
    try:
        levels = [float(x) for x in m.group(2).split()]
    except ValueError:
        return None
    return (m.group(1), levels) if levels else None


def _interval(x, fallback):
    return x if isinstance(x, int) and x >= 0 else fallback


def effective_setting(rec):
    """The alert setting that applies to an instance, from one alertsettings record, in LM's
    order: instance, instance group, device DataSource, nearest device group, DataSource default.
    Returns {source, expr, op, levels, trigger, clear, disabled}; op is None with no threshold."""
    g_trig = _interval(rec.get("globalAlertTransitionInterval"), 0)
    g_clear = _interval(rec.get("globalAlertClearTransitionInterval"), 0)
    levels = [("instance", rec)]
    if isinstance(rec.get("parentInstanceGroupAlertExpr"), dict):
        levels.append(("instance group", rec["parentInstanceGroupAlertExpr"]))
    if isinstance(rec.get("parentResourceDataSourceAlertExpr"), dict):
        levels.append(("device DataSource", rec["parentResourceDataSourceAlertExpr"]))
    for g in rec.get("parentDeviceGroupAlertExprList") or []:
        levels.append((f"group {g.get('groupFullPath') or g.get('groupId')}", g))
    disabled = bool(rec.get("disableAlerting"))
    found = None
    for source, lvl in levels:
        if lvl.get("alertEnabled") is False:
            disabled = True
        if found is None and (lvl.get("alertExpr") or "").strip():
            clear = lvl.get("alertClearTransitionInterval")
            if clear is None and lvl is rec:
                clear = rec.get("alertClearInterval")
            found = (source, lvl["alertExpr"].strip(),
                     _interval(lvl.get("alertTransitionInterval"), g_trig), _interval(clear, g_clear))
    if found is None:
        found = ("DataSource default", (rec.get("globalAlertExpr") or "").strip(), g_trig, g_clear)
    source, expr, trig, clear = found
    parsed = parse_expr(expr)
    return {"source": source, "expr": expr, "op": parsed[0] if parsed else None,
            "levels": parsed[1] if parsed else [], "trigger": trig, "clear": clear, "disabled": disabled}


def polls_needed(interval):
    """Polls in a row an LM trigger or clear interval asks for: the interval counts the polls after
    the first, so N asks for N + 1, and 0 (or unset) is the first poll."""
    return max(0, interval) + 1


def replay(polls, threshold, op, need_on, need_off, nodata_breaks=False):
    """Alert episodes in polls [(epoch, value or None), ...] (ascending), as [start, end] lists:
    start is the poll that triggered, end the poll that cleared (None if still open).
    need_on and need_off are polls in a row (see polls_needed), not LM's intervals."""
    hit_at = OPS[op]
    need_on, need_off = max(1, need_on), max(1, need_off)
    episodes, open_, on, off = [], None, 0, 0
    for t, v in polls:
        if no_data(v):
            if nodata_breaks:
                if open_:
                    open_[1] = t
                    episodes.append(open_)
                    open_ = None
                on = off = 0
            continue                     # hold: the counts in a row carry on
        hit = hit_at(v, threshold)
        if open_ is None:
            on = on + 1 if hit else 0
            if on >= need_on:
                open_, off = [t, None], 0
        else:
            off = 0 if hit else off + 1
            if off >= need_off:
                open_[1] = t
                episodes.append(open_)
                open_, on = None, 0
    if open_:
        episodes.append(open_)
    return episodes


def starting_in(episodes, start, end):
    return [e for e in episodes if start <= e[0] < end]


def sdt_applies(rec, dev_id, hds_id, inst_id, inst_group_id, group_ids):
    """Does an SDT history record cover this instance? By its type, then its itemId."""
    kind, item = (rec.get("type") or "").lower(), rec.get("itemId")
    if any(k in kind for k in ("eventsource", "batchjob", "configsource", "collector", "cluster",
                               "website", "logsource", "propertysource")):
        return False
    if "instancegroup" in kind:
        return item == inst_group_id
    if "instance" in kind:
        return item == inst_id
    if "datasource" in kind:
        return item == hds_id
    if "group" in kind:
        return item in group_ids
    if "device" in kind or "resource" in kind:
        return item == dev_id
    return False


def to_seconds(epoch):
    if not epoch:
        return None
    return epoch / 1000 if epoch > 1e11 else epoch


def sdt_windows(recs):
    """[(start, end)] epoch seconds, merged and sorted."""
    spans = []
    for r in recs:
        s = to_seconds(r.get("approximateStartEpoch") or r.get("startDateTime"))
        e = to_seconds(r.get("approximateEndEpoch") or r.get("endDateTime"))
        if s is None:
            continue
        if e is None and r.get("duration"):
            e = s + 60 * r["duration"]
        spans.append((s, e if e is not None else float("inf")))
    spans.sort()
    merged = []
    for s, e in spans:
        if merged and s <= merged[-1][1]:
            merged[-1] = (merged[-1][0], max(merged[-1][1], e))
        else:
            merged.append((s, e))
    return merged


def in_windows(t, windows):
    i = bisect.bisect_right([s for s, _ in windows], t) - 1
    return i >= 0 and t <= windows[i][1]


def merge_alerts(alerts):
    """LM alerts on one instance [(start, end or None)] -> episodes: alerts that overlap (one per
    severity) are one episode. One that starts after the last cleared is a new one, however soon:
    with a clear count of 1, LM re-alerts one poll after a clear (125 alerts, 2 minutes apart, on
    the test portal, 2026-12-07), and the replay counts those as separate episodes too."""
    eps = []
    for s, e in sorted(alerts, key=lambda a: a[0]):
        if eps and (eps[-1][1] is None or s < eps[-1][1]):
            eps[-1][1] = None if (eps[-1][1] is None or e is None) else max(eps[-1][1], e)
        else:
            eps.append([s, e])
    return eps


def match(replayed, real, slack, horizon):
    """Pair replayed and real episodes: they overlap, or start within slack seconds.
    Returns (matched, missed, extra, [start offsets of the matched, replay minus LM])."""
    def overlaps(a, b):
        ae, be = a[1] if a[1] is not None else horizon, b[1] if b[1] is not None else horizon
        return a[0] <= be + slack and b[0] <= ae + slack
    used, offsets = set(), []
    for r in replayed:
        best = None
        for i, l in enumerate(real):
            if i not in used and overlaps(r, l) and (best is None or abs(l[0] - r[0]) < abs(real[best][0] - r[0])):
                best = i
        if best is not None:
            used.add(best)
            offsets.append(r[0] - real[best][0])
    matched = len(used)
    return matched, len(real) - matched, len(replayed) - matched, offsets


def windows(start, end, size):
    """[start, end) in consecutive windows of at most size seconds."""
    out, s = [], start
    while s < end:
        out.append((s, min(s + size, end)))
        s += size
    return out


def window_size(collect_interval, instances, per_response):
    """Seconds of polls that fit in one data page."""
    rows = DATA_PAGE * FILL / (max(1, instances) if per_response else 1)
    return max(2 * collect_interval, int(rows * collect_interval))


def truncated(data, per_response):
    """Did a data call come back cut short?"""
    if data.get("nextPageParams"):
        return True
    rows = [len(i.get("time") or []) for i in (data.get("instances") or {}).values()]
    return bool(rows) and (sum(rows) >= DATA_PAGE if per_response else max(rows) >= DATA_PAGE)


# --- fetching ---------------------------------------------------------------

def instance_key(name):
    """Data responses key instances as 'name' or 'name [ID:n]': the id, else the name."""
    m = re.search(r"\[ID:(\d+)\]\s*$", name)
    return int(m.group(1)) if m else name.strip()


def fetch_polls(dev, hds, ds, dp, start, end, n_inst, per_response):
    """{instance id or name: [(epoch s, value or None)] ascending}, and the windows that were split."""
    size = window_size(ds["collectInterval"], n_inst, per_response)
    polls, splits = collections.defaultdict(dict), 0
    todo = windows(start, end, size)
    while todo:
        s, e = todo.pop(0)
        data = elm("DeviceDatasourceDataById", "DeviceDatasourceDataById", "--deviceId", str(dev["id"]),
                   "--id", str(hds), "--start", str(int(s)), "--end", str(int(e)), "--datapoints", dp)
        data = data[0] if data else {}
        if truncated(data, per_response) and e - s > 2 * ds["collectInterval"]:
            splits += 1
            size = max(2 * ds["collectInterval"], (e - s) // 2)
            todo = windows(s, end, size)          # this window again, and the rest, smaller
            continue
        names = data.get("dataPoints") or [dp]
        col = names.index(dp) if dp in names else 0
        for name, d in (data.get("instances") or {}).items():
            for t, row in zip(d.get("time") or [], d.get("values") or []):
                v = row[col] if col < len(row) else None
                polls[instance_key(name)][t / 1000] = None if no_data(v) else float(v)
    return {k: sorted(v.items()) for k, v in polls.items()}, splits


def group_ancestors(gid, cache):
    """gid and every group above it."""
    out = []
    while gid and gid not in out:
        out.append(gid)
        if gid not in cache:
            rows = elm("DeviceGroupById", "DeviceGroupById", "--id", str(gid), "-f", "id,parentId,fullPath")
            cache[gid] = rows[0] if rows else {}
        gid = cache[gid].get("parentId")
    return out


def lm_alerts(dev, ds, dp, start, end):
    """LM's alerts on this device for the DataSource and datapoint, starting in [start, end)."""
    found = []
    for cleared in ("true", "false"):
        rows = every("AlertList", "AlertList", "-F",
                     f'monitorObjectName:"{dev["displayName"]}",dataPointName:"{dp}",cleared:{cleared},'
                     f"startEpoch>:{int(start)},startEpoch<{int(end)}",
                     "-f", "id,instanceId,instanceName,resourceTemplateName,dataPointName,monitorObjectId,"
                           "startEpoch,endEpoch,severity,adAlert,sdted")
        found += [a for a in rows if a.get("monitorObjectId") == dev["id"] and a.get("dataPointName") == dp
                  and a.get("resourceTemplateName") in (ds["name"], ds.get("displayName"))]
    return found


def check_device(dev, ds, dp, args, group_sdts):
    """Everything for one device: (rows, left-out Counter, splits)."""
    left = collections.Counter()
    hdss = [h for h in every("DeviceDatasourceList", "DeviceDatasourceList", "--deviceId", str(dev["id"]),
                             "-F", f"dataSourceId:{ds['id']}", "-f", "id,dataSourceId")
            if h["dataSourceId"] == ds["id"]]
    if not hdss:
        left["device without the DataSource"] += 1
        return [], left, 0
    hds = hdss[0]["id"]
    insts = [i for i in every("DeviceInstanceList", "DeviceInstanceList", "--id", str(dev["id"]),
                              "-F", f"dataSourceId:{ds['id']}",
                              "-f", "id,name,displayName,deviceDataSourceId,groupId,stopMonitoring")
             if i.get("deviceDataSourceId") == hds]
    if not insts:
        left["device with no instances"] += 1
        return [], left, 0

    # one call per instance: the per-device list (…AlertSettingListOfDevice) takes no -F and timed
    # out after 120 s on a device with ~70 DataSources (2026-12-07); per instance takes about 1 s
    settings = {}
    for inst in insts:
        for rec in every("DeviceDatasourceInstanceAlertSettingListOfDSI", "DeviceDatasourceInstanceAlertSettingListOfDSI",
                         "--deviceId", str(dev["id"]), "--hdsId", str(hds), "--instanceId", str(inst["id"])):
            if rec.get("dataPointName") == dp:
                settings[inst["id"]] = effective_setting(rec)

    sdts = list(group_sdts.get(dev["id"], []))
    sdts += every("SDTHistoryByDeviceId", "SDTHistoryByDeviceId", "--id", str(dev["id"]))
    sdts += every("SDTHistoryByDeviceDataSourceId", "SDTHistoryByDeviceDataSourceId",
                  "--deviceId", str(dev["id"]), "--id", str(hds))
    sdts += [dict(s, _current=True) for s in every("AllSDTListByDeviceId", "AllSDTListByDeviceId", "--id", str(dev["id"]))]

    polls, splits = fetch_polls(dev, hds, ds, dp, args.t0 - WARMUP, args.t1, len(insts), args.per_response)
    alerts = lm_alerts(dev, ds, dp, args.t0, args.t1)
    by_inst = collections.defaultdict(list)
    ad_alerts = collections.Counter()
    for a in alerts:
        if a.get("adAlert"):
            ad_alerts[a.get("instanceId")] += 1
            continue
        by_inst[a.get("instanceId")].append((a["startEpoch"], a["endEpoch"] or None))

    rows = []
    for inst in insts:
        name = inst.get("displayName") or inst["name"]
        s = settings.get(inst["id"])
        if s is None:
            left["instance with no alert setting for the datapoint"] += 1
            continue
        if s["disabled"]:
            left["instance with alerting disabled"] += 1
            continue
        if not s["op"]:
            left["instance with no threshold"] += 1
            continue
        p = polls.get(inst["id"]) or polls.get(inst["name"]) or polls.get(name) or []
        if not any(v is not None for t, v in p if args.t0 <= t < args.t1):
            # not collected, or every poll No Data: its 0 episodes would read as an answer
            left["instance with no values in the period (not collected, or all No Data)"] += 1
            continue
        if inst.get("stopMonitoring"):
            left["instance not monitored now (kept: it may have been in the period)"] += 1
        groups = dev["_groups"]
        wins = sdt_windows([x for x in sdts
                            if sdt_applies(x, dev["id"], hds, inst["id"], inst.get("groupId"), groups)])
        on, off = polls_needed(s["trigger"]), polls_needed(s["clear"])
        slack = ds["collectInterval"] * (on + 2)
        horizon = args.t1 + WARMUP
        real = merge_alerts(by_inst.get(inst["id"], []))

        row = {"device": dev["displayName"], "instance": name, "expr": s["expr"], "setting from": s["source"],
               "trigger interval": s["trigger"], "clear interval": s["clear"],
               "trigger polls": on, "clear polls": off,
               "polls": sum(1 for t, _ in p if args.t0 <= t < args.t1),
               "no data polls": sum(1 for t, v in p if args.t0 <= t < args.t1 and v is None),
               "sdt windows": len(wins), "lm dynamic-threshold alerts (left out)": ad_alerts.get(inst["id"], 0)}

        current = starting_in(replay(p, s["levels"][0], s["op"], on, off, args.nodata_breaks),
                              args.t0, args.t1)
        m, miss, extra, offs = match(current, real, slack, horizon)
        row.update({"lm episodes": len(real), "current replay": len(current),
                    "matched": m, "missed": miss, "extra": extra,
                    "_offsets": [o / ds["collectInterval"] for o in offs]})
        row[f"current ({s['levels'][0]:g})"] = len(current)
        for thr in args.thresholds:
            eps = starting_in(replay(p, thr, s["op"], on, off, args.nodata_breaks), args.t0, args.t1)
            row[f"{thr:g}"] = len(eps)
            row[f"{thr:g} outside SDT"] = sum(1 for e in eps if not in_windows(e[0], wins))
        row["current outside SDT"] = sum(1 for e in current if not in_windows(e[0], wins))
        row["lm outside SDT"] = sum(1 for e in real if not in_windows(e[0], wins))
        rows.append(row)
    return rows, left, splits


# --- scope ------------------------------------------------------------------

def resolve_group(spec, subgroups):
    """The group's id and fullPath, and the ids of the groups whose devices count."""
    fields = "id,fullPath,parentId"
    if spec.isdigit():
        found = elm("DeviceGroupById", "DeviceGroupById", "--id", spec, "-f", fields)
    else:
        found = first_match("DeviceGroupList", "DeviceGroupList",
                            [f'fullPath:"{spec.strip("/")}"', f'name:"{spec}"'], fields)
    if not found:
        sys.exit(f"No device group {spec}")
    if len(found) > 1:
        sys.exit(f"{len(found)} groups match {spec}: " + ", ".join(g["fullPath"] for g in found[:10])
                 + ". Use the full path or the id.")
    g = found[0]
    ids = [g["id"]]
    if subgroups:
        below = every("DeviceGroupList", "DeviceGroupList", "-F", f'fullPath~"{g["fullPath"]}/"', "-f", fields)
        ids += [x["id"] for x in below if x["fullPath"].startswith(g["fullPath"] + "/")]
    return g, ids


def day_start(s, p, flag):
    try:
        d = datetime.date.fromisoformat(s)
    except ValueError:
        p.error(f"{flag} must be YYYY-MM-DD")
    return datetime.datetime(d.year, d.month, d.day, tzinfo=TZ).timestamp()


# --- output -----------------------------------------------------------------

def table(head, rows):
    cols = list(zip(head, *rows))
    widths = [max(len(str(c)) for c in col) for col in cols]
    line = lambda r: "| " + " | ".join(str(c).ljust(w) for c, w in zip(r, widths)) + " |"
    return "\n".join([line(head), "| " + " | ".join("-" * w for w in widths) + " |"] + [line(r) for r in rows])


def report(rows, left, args, scope, ds, splits):
    tot = lambda k: sum(r.get(k, 0) for r in rows)
    print(f"# Threshold what-if: {ds['name']} / {args.datapoint}\n")
    print(f"Scope: {scope}, {len(rows)} instances on {len({r['device'] for r in rows})} devices. "
          f"Period: {args.start} to {args.end} inclusive, Australia/Sydney. "
          f"No Data polls {'end an episode' if args.nodata_breaks else 'hold the state'}. "
          f"Run {time.strftime('%Y-%m-%d %H:%M %Z')}.\n")

    polls = lambda n: f"{n} poll{'s' if n != 1 else ''}"
    combos = collections.Counter((r["expr"], f'{r["trigger interval"]} ({polls(r["trigger polls"])})',
                                  f'{r["clear interval"]} ({polls(r["clear polls"])})', r["setting from"]) for r in rows)
    print("## Alert settings in use\n")
    print(table(["Threshold", "Trigger interval", "Clear interval", "From", "Instances"],
                [[e, t, c, src, n] for (e, t, c, src), n in combos.most_common()]) if combos else "None.")
    print()

    m, miss, extra, real = tot("matched"), tot("missed"), tot("extra"), tot("lm episodes")
    agree = m / (m + miss + extra) if (m + miss + extra) else 1.0
    offs = sorted(o for r in rows for o in r["_offsets"])
    print("## Validation: current thresholds replayed against LM's alerts\n")
    print(table(["LM episodes", "Replayed", "Matched", "Missed", "Extra", "Agreement"],
                [[real, tot("current replay"), m, miss, extra, f"{agree:.0%}"]]))
    if offs:
        print(f"\nMatched episodes start {offs[len(offs) // 2]:+.1f} polls from LM's start (median; "
              "+ = the replay starts later).")
    print()
    if not (m + miss + extra):
        print("Neither LM nor the replay has an episode in the period: nothing to validate against. "
              "The counts below are unchecked.\n")
    elif agree >= args.agree:
        print(f"The replay agrees with LM on {agree:.0%} of episodes (at least {args.agree:.0%} asked for), "
              "so the counts below can be relied on about as far.\n")
    else:
        print(f"**The replay does NOT mostly match LM: {agree:.0%} agreement, under the {args.agree:.0%} "
              "asked for. The counts below depend on it: do not rely on them until the difference is "
              "explained (see the per-instance CSV).**\n")

    print("## Episodes per threshold\n")
    body = [["current (each instance's own)", tot("current replay"), tot("current outside SDT")],
            ["LM's real alerts", real, tot("lm outside SDT")]]
    for thr in args.thresholds:
        k = f"{thr:g}"
        body.append([k, tot(k), tot(f"{k} outside SDT")])
    print(table(["Threshold", "Episodes", "Outside SDT"], body))
    hit = {f"{t:g}": sum(1 for r in rows if r.get(f"{t:g}")) for t in args.thresholds}
    print("\nInstances with at least one episode: " + ", ".join(f"{k}: {v}" for k, v in hit.items()) + ".")
    counts = [tot(f"{t:g}") for t in sorted(args.thresholds)]
    if any(a > b for a, b in zip(counts[1:], counts)):
        print("A higher threshold has more episodes than a lower one here. That is real, not a bug: a "
              "value that hovers between two thresholds stays over the lower one as one long episode, "
              "but crosses the higher one again and again.")
    print("The comparison (> or >=), trigger and clear polls are each instance's own; only the "
          "threshold changes.\n")

    print("## Left out\n")
    print(table(["Why", "Count"], [[k, v] for k, v in left.most_common()]) if left else "Nothing.")
    print(f"\n{sum(CALLS.values())} API calls ({', '.join(f'{k} {v}' for k, v in CALLS.most_common())}); "
          f"{splits} data windows split because a page came back cut short.")


def write_csv(rows, path):
    path.parent.mkdir(parents=True, exist_ok=True)
    keys = []
    for r in rows:
        keys += [k for k in r if k not in keys and not k.startswith("_")]
    with open(path, "w", newline="") as f:
        w = csv.DictWriter(f, fieldnames=keys, extrasaction="ignore")
        w.writeheader()
        for r in sorted(rows, key=lambda r: (r["device"].lower(), r["instance"].lower())):
            w.writerow(r)


def main():
    p = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    p.add_argument("-p", "--profile", default="config", help="elm profile (default: config)")
    p.add_argument("-c", "--config", metavar="PATH", help="elm config file, instead of --profile")
    p.add_argument("--datasource", required=True, metavar="NAME", help="DataSource: name or display name")
    p.add_argument("--datapoint", required=True, metavar="NAME", help="datapoint name, as in the DataSource")
    p.add_argument("--group", required=True, metavar="PATH|ID", help="device group: full path or id")
    p.add_argument("--subgroups", action="store_true", help="include the devices in every group below it")
    p.add_argument("--device", metavar="NAME", help="only this device of the group (display name), for a trial")
    p.add_argument("--start", required=True, metavar="YYYY-MM-DD", help="first day, Australia/Sydney")
    p.add_argument("--end", required=True, metavar="YYYY-MM-DD", help="last day (inclusive), Australia/Sydney")
    p.add_argument("--thresholds", type=float, nargs="+", default=[80, 85, 90], metavar="N",
                   help="thresholds to replay (default: 80 85 90)")
    p.add_argument("--nodata-breaks", action="store_true",
                   help="a No Data poll ends an episode and resets the counts (default: it holds the state)")
    p.add_argument("--page", choices=["instance", "response"], default="instance",
                   help="LM's 500-row data page: per instance (default, checked 2026-12-07) or per response")
    p.add_argument("--agree", type=float, default=0.8, metavar="SHARE",
                   help="validation agreement below which the report says not to rely on it (default: 0.8)")
    p.add_argument("--csv", metavar="PATH", help="per-instance CSV (default: tools/out/threshold-whatif-...csv)")
    p.add_argument("--jobs", type=int, default=4, metavar="N", help="devices checked at once (default: 4)")
    args = p.parse_args()
    args.t0 = day_start(args.start, p, "--start")
    day_start(args.end, p, "--end")       # validates it
    args.t1 = datetime.datetime.combine(datetime.date.fromisoformat(args.end) + datetime.timedelta(days=1),
                                        datetime.time(), tzinfo=TZ).timestamp()   # DST-safe
    if args.t1 <= args.t0:
        p.error("--end must be on or after --start")
    if args.t1 > time.time() + 86400:
        p.error("--end is in the future")
    args.per_response = args.page == "response"
    TARGET[:] = ["--config", args.config] if args.config else ["--profile", args.profile]

    try:
        found = first_match("DatasourceList", "DatasourceList",
                            [f'name:"{args.datasource}"', f'displayName:"{args.datasource}"'],
                            "id,name,displayName,collectInterval,dataPoints")
        if not found:
            sys.exit(f"No DataSource named {args.datasource}")
        if len(found) > 1:     # display names are not unique ("Memory" is several DataSources)
            sys.exit(f"{len(found)} DataSources are called {args.datasource}: "
                     + ", ".join(d["name"] for d in found) + ". Use the name.")
        ds = found[0]
        names = [d.get("name") for d in ds.get("dataPoints") or []]
        if names and args.datapoint not in names:
            sys.exit(f"{ds['name']} has no datapoint {args.datapoint}: " + ", ".join(names))
        group, gids = resolve_group(args.group, args.subgroups)
        devices = {}
        for gid in gids:
            for d in every("ImmediateDeviceListByDeviceGroupId", "ImmediateDeviceListByDeviceGroupId",
                           "--id", str(gid), "-f", "id,displayName,hostGroupIds"):
                devices[d["id"]] = d
        devices = sorted(devices.values(), key=lambda d: d["displayName"].lower())
        if args.device:
            devices = [d for d in devices if d["displayName"].lower() == args.device.lower()]
            if not devices:
                sys.exit(f"No device {args.device} in {group['fullPath']}")
        if not devices:
            sys.exit(f"No devices in {group['fullPath']}")
        err(f"{len(devices)} devices in {group['fullPath']}{' and below' if args.subgroups else ''}")

        # group SDTs: every group a device is in, and the groups above those, once each
        cache, group_sdts, sdt_of = {}, collections.defaultdict(list), {}
        for d in devices:
            d["_groups"] = set()
            for gid in str(d.get("hostGroupIds") or "").split(","):
                if gid.strip().isdigit():
                    d["_groups"].update(group_ancestors(int(gid), cache))
            for gid in d["_groups"]:
                if gid not in sdt_of:
                    sdt_of[gid] = every("SDTHistoryByDeviceGroupId", "SDTHistoryByDeviceGroupId", "--id", str(gid))
                group_sdts[d["id"]] += sdt_of[gid]
    except ElmError as e:
        sys.exit(f"elm failed: {e}")

    rows, left, splits, tty = [], collections.Counter(), 0, sys.stderr.isatty()
    with concurrent.futures.ThreadPoolExecutor(max_workers=max(1, args.jobs)) as pool:
        jobs = {pool.submit(check_device, d, ds, args.datapoint, args, group_sdts): d for d in devices}
        for done, job in enumerate(concurrent.futures.as_completed(jobs), 1):
            try:
                r, out, s = job.result()
                rows += r
                left += out
                splits += s
            except ElmError as e:
                left["device not checked: elm failed (see above)"] += 1
                err(f"\n{jobs[job]['displayName']}: {e}")
            if tty:
                err(f"\rdevices {done}/{len(jobs)}", end="" if done < len(jobs) else "\n")
            elif done % max(1, len(jobs) // 20) == 0 or done == len(jobs):
                err(f"devices {done}/{len(jobs)}")

    scope = group["fullPath"] + (" and subgroups" if args.subgroups else "") + (f", device {args.device}" if args.device else "")
    report(rows, left, args, scope, ds, splits)
    slug = re.sub(r"[^A-Za-z0-9._-]+", "_", f"{ds['name']}-{args.datapoint}-{args.start}-{args.end}")
    path = pathlib.Path(args.csv) if args.csv else OUT / f"threshold-whatif-{slug}.csv"
    write_csv(rows, path)
    err(f"Per-instance CSV: {path}")


if __name__ == "__main__":
    main()
