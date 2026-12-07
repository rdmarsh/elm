# elm tools

This directory holds standalone helper scripts that live alongside elm but are
**out of scope of the elm program itself**. They are handy things built on top of
elm and on learnings about the LogicMonitor API — one-off utilities, small
reports, and checks. They are **not** part of the elm CLI, are not built or
installed by `make`, and are intentionally **not documented in the main README**
(which stays focused on elm). Most accept `-p`/`--profile` to pick a credential
profile, the same as elm (default `config`).

The prefix says what a tool needs: **`elm-`** tools call elm (and take
`-p`/`--profile`), **`lm-`** tools use the Logic.Monitor PowerShell module and
whatever portal you `Connect-LMAccount`ed to, and a tool with **no prefix**
needs no portal at all. Every script responds to `-h`/`--help` (PowerShell:
`Get-Help ./tools/<script>.ps1 -Full`).

## Contents

Collectors
- [Collector scenarios](#collector-scenarios) — which command for which job
- [Run commands and scripts on collectors](#run-commands-and-scripts-on-collectors) — `tools/lm-collector-debug.ps1`, example scripts in `tools/groovy/`
- [Collector reachability](#collector-reachability) — `tools/lm-collector-reach.ps1`, `tools/elm-collector-reach-paste.sh`
- [Collector capacity matrix](#collector-capacity-matrix) — `tools/collector-capacity-matrix.py`
- [Collector status checks](#collector-status-checks) — `tools/elm-collector-status.py`

LogicModules
- [Module updates](#module-updates) — `tools/elm-module-updates.py`
- [Change advice](#change-advice) — `tools/elm-change-advice.py`
- [Datasource usage matrix](#datasource-usage-matrix) — `tools/elm-datasource-matrix.py`
- [Collection gaps](#collection-gaps) — `tools/elm-collection-gaps.py`
- [Threshold what-if](#threshold-what-if) — `tools/elm-threshold-whatif.py`

Comparing portals
- [Portal matrix](#portal-matrix) — `tools/portal-matrix.py`
- [Comparison page](#comparison-page) — `tools/elm-compare-portals.sh`
- [PDF report](#pdf-report) — `tools/report-pdf.sh`, `tools/report.css`

Portal reports and backups
- [Backups](#backups) — `tools/elm-backup.sh`, `tools/elm-collector-config-backup.py`
- [Group paths](#group-paths) — `tools/elm-group-paths.sh`
- [Host SDTs](#host-sdts) — `tools/elm-host-sdts.sh`
- [Duplicate devices](#duplicate-devices) — `tools/elm-duplicate-devices.py`
- [Missing groups and devices](#missing-groups-and-devices) — `tools/elm-missing-refs.py`
- [Stray spaces](#stray-spaces) — `tools/elm-whitespace.py`
- [Every row, past 10,000](#every-row-past-10000) — `tools/elm-page.py`

Profiles and tokens
- [Check what a token can reach](#check-what-a-token-can-reach) — `tools/elm-check-access.sh`
- [API speed test](#api-speed-test) — `tools/elm-speedtest.sh`
- [Profiles in a sandbox](#profiles-in-a-sandbox) — `tools/sbx-creds.sh`
- [A profile limited to some commands](#a-profile-limited-to-some-commands) — `tools/elm-profile-limit.sh`

Maintaining elm
- [Swagger gaps](#swagger-gaps) — `tools/elm-swagger-gaps.py`

- [Ask in plain English](#ask-in-plain-english) — `samara/`

## A profile limited to some commands

`tools/elm-profile-limit.sh SET PORTAL` makes `PORTAL_SET.ini` from
`PORTAL.ini` in `~/.config/logicmonitor/credentials`: the same credentials, no
`format` line, and `allowed_commands` set to the commands in SET. Any other
command exits 3 without sending a request. The new file is mode 600 and never
printed. `-l` lists the sets; add one with a line in the script's `SETS`.

```shell
tools/elm-profile-limit.sh collector portal01 portal02  # portal01_collector.ini, portal02_collector.ini
tools/elm-profile-limit.sh rules portal01                # alert rules, escalation chains, integrations ...
tools/elm-profile-limit.sh -c 'DeviceList,Alert*' noc portal01   # your own list: portal01_noc.ini
elm -p portal01_collector CollectorList -F isDown:true
```

## Profiles in a sandbox

`tools/sbx-creds.sh` copies a credential profile from your Mac into a Docker
sandbox (`sbx`), so an assistant working there can run elm without the
credentials being in the repo it mounts. Run it on the host. The file goes to
the sandbox's own `~/.config/logicmonitor/credentials/` with mode 600, and is
never printed.

```shell
tools/sbx-creds.sh avail                           # the profiles you can copy
tools/sbx-creds.sh -s claude-elm cp config           # copy config.ini in
tools/sbx-creds.sh -s claude-elm cp portal01         # another portal, same name
tools/sbx-creds.sh -s claude-elm cp portal01 config  # swap portal01 in as the default
tools/sbx-creds.sh -s claude-elm ls                  # what the sandbox has
tools/sbx-creds.sh -s claude-elm rm portal01         # take it out again
tools/sbx-creds.sh -a ls                             # every sandbox: -a works with cp, rm and ls
tools/sbx-creds.sh -a rm --all                       # every profile from every sandbox (asks first)
```

`export SBX=claude-elm` (in `~/.zshrc`, say) saves typing `-s`. Inside the sandbox, `config` is the
profile used without `-p`, and the one `make testbasic` needs, so make it the
test portal. Give other portals their own name and an `allowed_commands` line.
A recreated sandbox starts without them: run it again. With `-a`, a sandbox
that fails (stopped, say) is reported and the rest still run.

## API speed test

`tools/elm-speedtest.sh` times the LM API response for each credential profile
across a set of endpoints. Useful for comparing latency across portals or
networks. Credentials are kept in memory only, never written to disk. If
any profile has identical credentials to `config`, `config` is skipped
automatically to avoid duplicate results.

```shell
# default endpoints (AdminList, DeviceList, AuditLogList)
tools/elm-speedtest.sh

# custom endpoints
tools/elm-speedtest.sh ReportList DeviceGroupList WebsiteList
```

Available list endpoints:
`AdminList` `AlertRuleList` `ApiTokenList` `CollectorGroupList` `CollectorList`
`ConfigSourceList` `DashboardGroupList` `DatasourceList` `DeviceGroupList`
`DeviceList` `EscalationChainList` `EventSourceList` `IntegrationList`
`NetscanList` `RecipientGroupList` `ReportGroupList` `ReportList` `RoleList`
`SDTList` `WebsiteGroupList` `WebsiteList`

## Ask in plain English

Samara, the web page where people who don't use elm ask questions such as
"what devices have alerting disabled?", grew out of this folder and now lives
in [`samara/`](../samara/README.md) at the top of the repo.

## Check what a token can reach

`tools/elm-check-access.sh` sends one small request per command and reports
whether the profile's API token is actually allowed to run it. A profile has two
separate limits — `allowed_commands` in its `.ini` (what elm will run) and the
LogicMonitor role behind its token (what LM will answer) — and this shows where
they disagree, so you can widen the role or trim the list.

```shell
tools/elm-check-access.sh -p ai        # the commands that profile allows
tools/elm-check-access.sh --all -q     # everything the token can reach
```

`--json` gives the same thing machine-readably, each command with the API path
it calls and its status, which is what lines results up with LogicMonitor role
areas.

It prints `ok`, `denied by LM (403)` or `needs id` per command, then an
`allowed_commands` line holding just the ones that answered, ready to paste into
the profile. Commands needing an id are left out of that line: they cannot be
checked without real ids, so add back the ones you use.

## Backups

Two read-only snapshotters that record what a portal looks like for auditing and
change-tracking. Neither is a **restore** mechanism — elm is read-only and LM has
no bulk import; the value is a diffable record of what the portal looked like.
The tools do **not** version anything themselves — each run overwrites the
previous snapshot in place. To get history you either version it yourself (point
a separate git repo at the backup dir and commit after each run, then `git log
-p` shows exactly what changed) or pass `--date`, which writes each run under a
UTC datestamp subdir (`.../YYYY-MM-DD/`) so different days don't overwrite each
other. Both label output by LM **account name** (resolved from elm's own request
URL, not the credentials `.ini`), default their root to `$ELM_BACKUP_DIR` or
`~/elm-backup` (**outside** this code repo so a backup is never committed), and
refuse to write inside a git work tree unless `--dir` is given explicitly.

`tools/elm-backup.sh` dumps configuration **objects** — alerting (alert rules,
escalation/action chains, action rules, recipient groups, integrations) and
collectors (collector/group/version lists) — one JSONL file per endpoint
(`<endpoint>.jsonl`). Active/historical alerts are excluded (transient telemetry,
not config).

```shell
tools/elm-backup.sh                       # default profile -> ~/elm-backup/<account>/
tools/elm-backup.sh -p prod --date        # prod, history kept by date
ELM_BACKUP_DIR=/srv/lm tools/elm-backup.sh
```

`tools/elm-collector-config-backup.py` captures the thing `elm-backup.sh` leaves
out: each collector's actual **config files** (`collectorConf`, `wrapperConf`,
`sbproxyConf`, `watchdogConf`, `websiteConf`), decoded into a per-collector tree
(`collectors/<id>-<hostname>/<conf>`) — one text file per non-empty conf, so diffs
are clean. Those fields are permission-gated: LM only returns them to a token
whose `userPermission` on the collector includes `write` (Manage); a read-only
token gets `"{}"`. The tool reads `userPermission` up front, so it **skips**
read-only collectors (reporting a summary) and RBAC-scoped tokens back up exactly
what they can. If **no** collector is readable it aborts (exit 3) and writes
nothing rather than leaving a tree of empty files.

```shell
tools/elm-collector-config-backup.py               # default profile
tools/elm-collector-config-backup.py -p prod --date
```

## Collector scenarios

Both collector scripts are PowerShell 7: start `pwsh`, `Connect-LMAccount` to
the portal, then run them. Running Collector Debug needs a Manage-level API
token. Anything that names a collector, group or device takes a number as an
id and text as a name; several are comma-separated. Run either script with no
arguments to list the collector groups.

**1. I want to check every collector in a group can reach everything that group monitors.**

```pwsh
./tools/lm-collector-reach.ps1 -Group "Site A"
```

Lists each device and check where the group's collectors disagree. Under
auto-balance, a disagreement means the device works or not depending on which
collector LM puts it on.

**2. I want to add a new collector to a group.** Install it outside the group,
then check it reaches everything the group's collectors reach:

```pwsh
./tools/lm-collector-reach.ps1 -Group "Site A" -WithCollector newedge02
./tools/lm-collector-reach.ps1 -Collector old01 -WithCollector newedge02   # replacing one collector
```

Without a Manage token, `tools/elm-collector-reach-paste.sh --name "Site A"`
prints the same check to paste into the new collector's debug console in the
portal (see [Collector reachability](#collector-reachability)).

**3. I want to move devices from one group to another.**

```pwsh
./tools/lm-collector-reach.ps1 -Group "Old Site" -ToGroup "New Site"
./tools/lm-collector-reach.ps1 -Collector legacy01 -ToGroup "New Site"   # the devices on one collector
```

Ends with READY / PARTIAL / BLOCKED for each device, and says when a device
is not reached from its current collectors either (so the move is not what
breaks it).

**4. I want to move a device (or a few) into a group.**

```pwsh
./tools/lm-collector-reach.ps1 -Group "Site A" -WithDevice server01,server02
./tools/lm-collector-reach.ps1 -Collector collector01 -WithDevice server01      # onto one collector
```

Same verdict, with each device's current collector as its baseline.

**5. I want to run a Groovy or PowerShell script on every collector in a group.**

```pwsh
./tools/lm-collector-debug.ps1 -Group "Site A" -Script check.groovy
./tools/lm-collector-debug.ps1 -Group "Site A" -Script check.ps1       # Windows collectors only
```

**6. I want to run a Groovy or PowerShell script on one collector.**

```pwsh
./tools/lm-collector-debug.ps1 -Collector collector01 -Script check.groovy
```

**7. I want to open a debug prompt on every collector in a group, or on one.**

```pwsh
./tools/lm-collector-debug.ps1 -Group "Site A" -Interactive
./tools/lm-collector-debug.ps1 -Collector collector01 -Interactive
```

Each command you type runs on all of them and shows each one's answer. `help`
lists the commands, `exit` quits.

**8. I want to run a debug command (e.g. `!ping`) on every collector in a group, or on one.**

```pwsh
./tools/lm-collector-debug.ps1 -Group "Site A" -Command '!ping 10.0.0.5'
./tools/lm-collector-debug.ps1 -Collector collector01 -Command '!tlist'
```

Use single quotes, so PowerShell passes the command through untouched.

## Run commands and scripts on collectors

`tools/lm-collector-debug.ps1` runs a script or a debug command on one or more
LM collectors via Collector Debug and prints (or saves) each collector's
output. It is a **generic** runner:

- `-Script x.groovy` runs Groovy, on any collector.
- `-Script x.ps1` runs PowerShell, on Windows collectors only (Linux ones are
  skipped with a warning).
- `-Command '!...'` sends a debug command as-is, as typed in the portal's
  debug window.
- `-Interactive` gives a prompt: each command you type runs on every target.

`tools/groovy/` holds two small Groovy scripts for it: `hello.groovy`, a smoke
test, and `dump-hostprops.groovy`, which checks `-WithHostProps`. Your own
scripts (e.g. a collector health check that reports JVM heap, disk, and task
queue stats) live wherever you keep them. Unlike the elm-based tools it is
**self-contained** — only the Logic.Monitor PowerShell module and one
`Connect-LMAccount` session are needed, no elm, bash, jq, or jinja2. Collector
Debug requires a Manage-level API token (a read-only token gets "Access
denied").

```pwsh
# run your own health-check script against one collector, save its output
./tools/lm-collector-debug.ps1 -Script ~/lm-collector-toolkit/CollectorHealthCheck.groovy `
    -Collector collector01 -OutFile ./collector01.txt

# run against a list of collectors; one output file per collector
./tools/lm-collector-debug.ps1 -Script ~/lm-collector-toolkit/CollectorHealthCheck.groovy `
    -Collector collector01,collector02,collector03 `
    -OutputDir ~/logicmonitor/collector_health
```

Collectors are matched by numeric id, hostname, or description — an
unambiguous substring is enough (e.g. `collector01` resolves against
`CORP\COLLECTOR01`). `-Device` can be used instead of, or alongside,
`-Collector`: each device name is resolved to the collector it currently runs
on, which is handy when you think in terms of monitored hosts rather than
collector hostnames. See `-h`/`--help` (or the script's own comment header)
for `-WithHostProps` (binds a device's real host properties, for
device-scoped rather than collector-scoped scripts) and other options.

### Which collector group can reach this device?

`-Command` sends any Collector Debug command as-is (what you would type in
the portal's debug window) instead of a script, and `-Group` runs on
every active collector in each named group (by id or exact name). Together
they answer "which group should monitor this device?" in one go:

```pwsh
./tools/lm-collector-debug.ps1 -Group "Site A","Site B","DMZ" `
    -Command '!wmi h=10.0.0.5 SELECT Caption FROM Win32_OperatingSystem'
```

Each result header names the collector and its group. For an auto-balance
group, choose one where every collector answers, because LM may place the
device on any of them. Any debug command works (`!ping`, `!snmpget`, ...).
For many devices at once, use [`lm-collector-reach.ps1`](#collector-reachability).

There is no built-in "every collector" or pattern flag — `-Collector` always
wants an explicit list. Build that list yourself with `Get-LMCollector` (the
same cmdlet the script uses internally), then pass its output straight
through. This stays self-contained — one `Connect-LMAccount` session, no
elm needed:

```pwsh
# every active collector
$targets = (Get-LMCollector -BatchSize 1000 | Where-Object { $_.status -eq 1 }).hostname
./tools/lm-collector-debug.ps1 -Script ~/lm-collector-toolkit/CollectorHealthCheck.groovy `
    -Collector $targets -OutputDir ~/logicmonitor/collector_health

# only collectors matching a pattern (hostname or description)
$targets = (Get-LMCollector -BatchSize 1000 | Where-Object {
    $_.status -eq 1 -and ($_.hostname -like '*edge*' -or $_.description -like '*edge*')
}).hostname
./tools/lm-collector-debug.ps1 -Script ~/lm-collector-toolkit/CollectorHealthCheck.groovy `
    -Collector $targets -OutputDir ~/logicmonitor/collector_health
```

## Collector reachability

"Can these collectors reach these devices?" — before adding a collector to a
group, or moving devices into one. The full walkthrough, with sample output,
is [`examples/collector-readiness.md`](../examples/collector-readiness.md).

- `tools/lm-collector-reach.ps1` tests a group's devices from the group's own
  collectors and compares them. Add `-WithCollector` to vet a new collector
  against those devices, `-ToGroup` to check whether they could move to
  another group, or `-WithDevice` to check whether other devices could move
  into this one (READY / PARTIAL / BLOCKED per device). `-Collector` uses
  particular collectors as the setup instead of a group. `-Port` tests the TCP
  ports you name instead of the built-in checks, and `-PassThru` also sends the
  results down the pipeline as objects. Needs a Manage-level API token.
- `tools/elm-collector-reach-paste.sh` prints the same Groovy check for you to
  paste into Collector Debug in the portal yourself. It needs only elm's
  read-only token, for when you cannot get a Manage one.
- For a single device, `lm-collector-debug.ps1 -Group ... -Command` (above) is
  quicker.

`-Group` (or `-Collector`) is the existing setup: its devices and its
collectors. At most one `-With...` or `-To...` option says what changes:

| Command | Answers |
|---|---|
| `-Group G` | Do G's collectors agree? |
| `-Group G -WithCollector X` | Can collector X join G? |
| `-Group G -ToGroup H` | Can G's devices move to group H? |
| `-Group G -WithDevice D` | Can device D move into G? |
| `-Collector X` | Do X's devices answer X (or, with several collectors, do they agree)? |
| `-Collector X -WithCollector Y` | Can Y take over X's devices (a one-for-one replacement)? |
| `-Collector X -ToGroup H` | Can X's devices (e.g. a collector being retired) go to H? |
| `-Collector X -WithDevice D` | Can device D be pinned to collector X? |

`-ToGroup` and `-WithDevice` end with READY / PARTIAL / BLOCKED per device.

```pwsh
./tools/lm-collector-reach.ps1                                    # list groups
./tools/lm-collector-reach.ps1 -Group 42 -WithCollector newedge02  # vet a new collector
./tools/lm-collector-reach.ps1 -Group 42 -ToGroup "Site B"         # check a move
./tools/lm-collector-reach.ps1 -Group 42 -WithDevice server01      # move one device in
./tools/lm-collector-reach.ps1 -Group 42 -Port 5985,5986 -PassThru | Where-Object Result -ne pass
```

## Collector capacity matrix

`tools/collector-capacity-matrix.py` needs no portal: it works out the highest
normal per-collector utilisation an auto-balance group can run at so that, if
k collectors fail, the survivors stay under a target ceiling
(`target × (N − k) / N`). Markdown by default; `--combined`, `--jira` and
`--csv` change the layout.

```shell
tools/collector-capacity-matrix.py              # 80% target, groups of 1..N
tools/collector-capacity-matrix.py -t 70 --csv
```

## Collector status checks

`tools/elm-collector-status.py` makes one page of what every up collector's own
status check found: the daily self-check on LM's Status Check page (memory,
proxy settings in agent.conf, its modules, how many tasks of each collection
method return no data). Findings are listed worst first with LM's words for
what is wrong, then any check that has stopped running, then the down
collectors, which have no result. A read-only token is enough, and reading the
result does not start a new check.

```shell
tools/elm-collector-status.py > collectors.md && tools/report-pdf.sh collectors.md
tools/elm-collector-status.py -p prod --jsonl | jq -r 'select(.status=="WARN") | .check' | sort | uniq -c
```

Run it from cron each morning (`-h` has the line) and open the HTML page.
`--all` lists the collectors with nothing to report too.

## Datasource usage matrix

`tools/elm-datasource-matrix.py` builds a device-by-datasource usage matrix for
every datasource whose **name** matches a pattern, as a GitHub Flavored Markdown
table. Each row is a device (device ID, then device name); each remaining column
is a matching datasource; a cell holds a tick (✓) where the datasource is
applied and is blank otherwise. It pivots one `AssociatedDeviceListByDataSourceId`
call per matching datasource, so the cost is one API call per datasource — not
one per device.

```shell
# all NTP datasources on the sandbox (case-insensitive by default)
tools/elm-datasource-matrix.py NTP

# against another portal
tools/elm-datasource-matrix.py -p prod NTP

# case-sensitive match, and CSV output for spreadsheets
tools/elm-datasource-matrix.py -s NTP
tools/elm-datasource-matrix.py --csv NTP

# regex (-x): match NTP only at the start or end of the name
tools/elm-datasource-matrix.py -x '^NTP|NTP$'

# regex OR: NTP or Ping in one run (LM can't OR repeated -F, so each
# branch becomes its own server call and the results are unioned)
tools/elm-datasource-matrix.py -x 'NTP|Ping'
```

Example output (columns are padded so the raw Markdown lines up):

```text
|  ID | Device | Cisco_NTP | NTPv4 | Acme_Cisco_NTP_Peer |
| --: | ------ | :-------: | :---: | :-----------------: |
| 101 | host-a |           |   ✓   |                     |
| 102 | host-b |           |   ✓   |                     |
| 103 | host-c |     ✓     |       |          ✓          |
```

The match is **case-insensitive by default**, so `ntp`, `NTP` and `Ntp` all
match `NTPv4` and `Cisco_NTP`. Pass `-s`/`--case-sensitive` (the same flag as
ripgrep) to narrow it — then `NTP` no longer matches incidental substrings such
as `AccessPoi`*`ntP`*`erformance` or `OverCurre`*`ntP`*`rotectors`. Pass
`-x`/`--regex` to treat the pattern as a Python regular expression; anchor with
`^` and `$` to match only at the start or end of the name, so `'^NTP|NTP$'`
matches `NTP`, `NTPv4` and `Cisco_NTP` but not a mid-string `Cisco_NTP_Stats`.
(Regex mode still narrows server-side: it derives a literal substring from the
pattern — e.g. `NTP` from `'^NTP|NTP$'` — for the `name~` filter, then refines
with the full regex client-side, so the full datasource list is never
downloaded.) `--csv` emits `id,device,<datasource…>` rows with `1`/`0` cells for
spreadsheets. To avoid an unusably large matrix, the tool aborts if more than
`--max-cols` datasources match (default 20 — each is also one API call, checked
before any are made) or more than `--max-rows` devices would be rows (default
1000, LM's per-request row cap — every call uses `-s0`, a single max-size page,
so beyond ~1000 the underlying device lists truncate anyway); narrow the pattern
or pass `--max-cols N` / `--max-rows N` (`0` = unlimited).
**Real devices only:** rows are restricted to actual devices (`deviceType` 0 or
1); everything else LM models as a "device" — LM Services / Service Insight,
cloud accounts and resources (AWS, Azure), Kubernetes resources — is excluded,
and this is not configurable. Datasources with no remaining devices are dropped
(empty columns), and only devices using at least one matching datasource appear
as rows. "Applied" is the live device→datasource association, not the daily
`auto.activedatasources` property.

## Threshold what-if

`tools/elm-threshold-whatif.py` answers "how many alerts would we have had at
a lower threshold?" for one datapoint across the devices in a group. It
replays each instance's raw polls against other thresholds (default 80, 85
and 90) and counts alert episodes, not points: an episode starts after the
instance's trigger count of polls in a row at or over the threshold, and ends
after its clear count of polls under it.

```shell
tools/elm-threshold-whatif.py -p portal01 --datasource NAME --datapoint NAME \
    --group 'Customers/Example' --subgroups --start 2026-11-01 --end 2026-11-30
tools/elm-threshold-whatif.py ... --device example-esx01    # one device first
```

- LM's trigger and clear intervals count the polls after the first: an
  interval of 2 needs 3 polls in a row, 0 the first poll.
- The comparison, trigger and clear polls are each instance's own, from its
  alert settings in LM's order (instance, instance group, device DataSource,
  nearest device group, DataSource default). Only the threshold changes.
- `--datasource` takes the DataSource name; a display name works only when
  no other DataSource shares it (several are called "Memory").
- No Data polls hold the state; `--nodata-breaks` makes them end an episode.
- Every total is given twice: all episodes, and only those that started
  outside an SDT covering the instance.
- It replays each instance's current threshold too and matches that against
  LM's real alerts (matched, missed, extra). Below `--agree` (default 80%) the
  report says plainly not to rely on the other numbers.
- Dates are Australia/Sydney and `--end` is inclusive.
- The per-instance CSV goes to `tools/out/`, which git ignores: it has device
  and instance names, never values.
- Unit tests for the replay: `python3 -m unittest discover -s tools/tests`.

## Collection gaps

`tools/elm-collection-gaps.py` finds datasource instances that are not
collecting. A DataSource upgrade can stop collection with no error, and nothing
alerts on data that never arrives, so run it across a portal now and then, or
with `--datasource` straight after an upgrade (a bulk "poll now").

```shell
tools/elm-collection-gaps.py --device web01                 # one device
tools/elm-collection-gaps.py --datasource WinCPU            # after upgrading WinCPU
tools/elm-collection-gaps.py -p portal01 --jobs 8 > gaps.md # the whole portal
tools/elm-collection-gaps.py --jsonl | jq -r 'select(.list == "stopped") | .device' | sort -u
```

It reports three lists, each grouped by DataSource with the most instances
first, so one bad DataSource stands out:

- **Stopped**: polled before, but not in the last `--intervals` collect
  intervals (default 3; the interval is the DataSource's `collectInterval`)
  and not in the last `--min-age` minutes (default 30). The floor is there
  because Azure Insights and slow batchscripts often run several minutes
  late: at 3 intervals alone, the test portal's "stopped" list was all lag.
- **No data in the last `--lookback` hours** (default 24): never collected,
  or stopped before then. Usually AppliesTo, credentials or access.
- **Polled, but all No Data**: polled on schedule, but every value of every
  poll in the window is No Data. The collector runs it and gets nothing back.
  No Data is normal for some DataSources (drop tables, error reasons), so a
  whole-portal run counts these per DataSource, and `--nodata` lists them;
  `--device` and `--datasource` always list them.

Each row has the device, the instance, when it last collected and how many
intervals ago that was. The report ends with what was left out and why: dead
devices, devices whose collector is down, devices, DataSources and instances
in SDT or with monitoring disabled, DataSources with no instances, and modules
that are not DataSources (ConfigSources etc.). Progress goes to stderr.

How it works: an instance's `lastCollectedTime` is `0` for every DataSource
(only ConfigSources fill it in), so the times come from the data instead. Per
device it lists the DataSources and instances (two calls), then makes one
`DeviceDatasourceDataById` call per DataSource over the last few intervals: the
rows are the polls. A DataSource with an instance that has no rows gets a
second call over `--lookback`, with one datapoint, to find its last poll.
Rows of No Data still count as polls, so a device that is up but returning
nothing shows in the third list, not the first.

Cost: about one call per DataSource per device, so a whole portal is slow;
`--jobs` (default 4) runs that many at once, and a 429 is retried with a
growing wait. On a test portal of 387 live devices, `--jobs 8` took 7
minutes and 3,400 calls. `--datasource` only visits the devices that DataSource applies
to. It reads, never writes.

## Missing groups and devices

`tools/elm-missing-refs.py` lists the dashboards, reports and alert rules that
name a group or device the portal no longer has: a renamed or moved group, a
retired device. Nothing in LM warns about these: the widget goes blank, the
report comes out empty, the alert rule stops routing.

```shell
tools/elm-missing-refs.py                          # dashboards, reports and alert rules
tools/elm-missing-refs.py -p portal01 rules        # just the alert rules
tools/elm-missing-refs.py --group "Servers/Old DC" # before removing a group: what uses it
tools/elm-missing-refs.py --group 123 dashboards   # the same, by group id
tools/elm-missing-refs.py --portal portal01 > missing.md   # dashboard and report names link to the portal
tools/elm-missing-refs.py --jsonl | jq -r 'select(.problem == "no group") | .name' | sort -u
```

```
## Alert rules: 2 missing

| Alert rule | Priority | Problem | Name | Moved to? |
|---|---|---|---|---|
| Web critical | 11 | no group | Servers/Web* | ~admin/Obsolete/Web |
| Lab test | 10001 | no device | lab-web01 |  |
```

The problems are **no group**, **no device** (no display name or hostname
matches), **not in group** (both exist, but no matching device is in a
matching group or below it), **no token** (a `##token##` the dashboard
doesn't set) and **no dashboard** (a dashboard report's dashboard is gone).
Dashboard tokens such as `##defaultResourceGroup##` are filled in first.
**Moved to?** suggests up to three groups with the same last name, which is
usually where a moved group went.

With `--portal NAME`, the subdomain before `.logicmonitor.com`, each
dashboard and report name links to its page in the portal (jsonl: a `url` on
each). Alert rules have no page of their own, so they stay plain;
`--url-template rules=URL` adds a link if yours do (placeholders `{portal}`
and `{id}`, and the same for `dashboards=` and `reports=`).

Globs are matched generously (`*` crosses `/`, any case), so anything listed
really matches nothing. Tokens set on a single widget rather than the
dashboard aren't read yet, so such a widget can show as "no token".

`--group` checks a group, and every group below it, before you remove it. It
lists each widget, report and alert rule that names it, a subgroup, or a glob
that takes it in. Globs that take in everything (`*`) are left out, because
removing one group doesn't break them. A widget that names only a device
keeps working wherever the device goes.

## Duplicate devices

`tools/elm-duplicate-devices.py` finds devices that are probably one machine added
twice: once by IP and once by FQDN, say, so its data and alerts are split
between the two.

```shell
tools/elm-duplicate-devices.py                        # the whole portal
tools/elm-duplicate-devices.py -p portal01 --min 100  # only pairs that agree on everything
tools/elm-duplicate-devices.py --portal portal01 > dupes.md   # device names link to the portal
tools/elm-duplicate-devices.py -p portal01,portal02 --across  # monitored in both portals
tools/elm-duplicate-devices.py --jsonl | jq -r 'select(.matched == .compared) | [.a.id, .b.id] | @tsv'
```

```
| # | Match | Device | Monitored as | Status | Other device | Monitored as | Status | Matched on | Differs |
|---:|---|---|---|---|---|---|---|---|---|
| 1 | 7 of 7 (100%) | WEB01 | 192.0.2.10 | normal | web01.example.com | web01.example.com | normal | serial, mac, sysname, address, name, os, memory | - |
| 2 | 1 of 3 (33%) | db01 | db01.example.com | normal | 10.0.0.5 | 10.0.0.5 | dead | address | serial, sysname |
```

It compares seven things, each only when both devices have a value:

- **serial**: any auto property with "serial" in its name (BIOS, Cisco,
  Fortinet, entPhysical ...)
- **mac**: `auto.network.mac_address`
- **sysname**: `system.sysname`, the name the device gives itself
- **address**: one is monitored at an address in the other's `system.ips`
  or `auto.network.address` (loopback and link-local left out)
- **name**: the short display name or hostname, so `WEB01` matches
  `web01.example.com`
- **os**: `auto.os.version`
- **memory**: `system.totalphysicalmemory`, within 2% (8.00GB and 7.99GB agree)

"x of y" is how many of the checks both devices could be compared on agree.
A pair is listed only if serial, mac, sysname or address match. Name, os and
memory only count in the score: two customers can each have a web01, and on
the test portal 9 devices run Windows build 10.0.17763 and 11 have 8 GB. So
read os or memory under Differs as strong evidence of two machines, and under
Matched on as a weak hint. A low score means
values differ, so it is more likely two machines sharing one thing, such as
a cluster address. A value on more than `--max-share` devices (default 4),
such as "To be filled by O.E.M.", identifies nothing and is ignored.

**Two or more portals** (`-p portal01,portal02`): a device monitored in both,
after a migration or by two teams, is a pair across them, and the table gains
a Portal column for each side. `--across` lists only those pairs, not each
portal's own. Across portals an address match is weak (customers reuse
private IPs: 10.0.0.5 in one portal is rarely 10.0.0.5 in the other), so a
pair across needs a serial, mac or sysname match; address and name still
count in its score. `--max-share` counts within each portal, so one device in
both is not mistaken for a common value. Checked with `-p config,ai`, two
profiles on the same portal (2026-11-05): 74 pairs across, exactly the 72
devices with a serial, MAC or sysname matched with themselves, plus the
IP/FQDN pair both ways round.

`--portal NAME` (the bit before `.logicmonitor.com`) makes each device name a
link to it in Resources (jsonl: a `url` on each device). The id alone does
not open a device; with the root group in front it does, whatever group the
device is in: `.../santaba/uiv4/resources/treeNodes?resourcePath=resourceGroups-1%2Cresources-{id}`
(checked by hand, 2026-11-05); with several portals, `--portal
portal01=acme,portal02=acme2` names each profile's. `--url-template` overrides it, with `{portal}`
and `{id}`. As with the module tools, the portal name is not worked out from
elm: only `-f api` and `-vv` show it, and both show credential material too.

One DeviceList query, real devices only (`deviceType` 0), paged 1,000 at a
time by id (`-S id -F id>LAST`) rather than by offset, so it gets past LM's
10,000-row limit; each page is cut down to the compared values as it arrives,
so memory stays small. About a second for 600 devices on the test portal
(2026-11-05), where it found the IP/FQDN pair it was written for and one more;
paging was checked there with 100-device pages, not yet on a portal over
10,000. It reads, never writes.

## Stray spaces

`tools/elm-whitespace.py` finds names, descriptions and properties with a space
at the start or end. A value typed as `"NSW "` looks like `NSW` in the portal,
but an AppliesTo, filter or report that asks for `NSW` misses it.

It checks every text field of devices, groups, websites, collectors, alert
rules, escalation chains, recipient groups, dashboards, widgets, reports, users,
roles and netscans, and the name and value of each custom property. Spaces,
tabs, non-breaking spaces and zero-width characters all count. Multi-line text
and a few fields LM pads itself (widget unit labels, a user's last action) are
left out.

```shell
tools/elm-whitespace.py                               # the whole portal
tools/elm-whitespace.py -p portal01 DeviceList DeviceGroupList
tools/elm-whitespace.py --all-properties              # system, auto and inherited too
tools/elm-whitespace.py --jsonl | jq -r .field | sort | uniq -c
```

```
command          id   name    field                          where  value
DeviceList       101  web01   customProperties[site.id]      end    "NSW "
DeviceGroupList  42   Azure   extra.services.VIRTUALMACHINE.deviceDisplayNameTemplate  end  "##system.azure.resourcename## "
AdminList        7    user01  firstName                      start  " Alex"
```

The value is in JSON quotes so the space shows. A property name with a space is
listed as `customProperties[NAME] (name)`.

`--files` checks saved records instead of asking LM: `.json` (one record, a
list, or `elm -f json` output), `.jsonl`, and `.xml` LogicModule exports, every
one under a directory. Nothing is sent, so it works on a backup:

```shell
cd ~/backups && tools/elm-whitespace.py --files .          # everything saved
tools/elm-whitespace.py --files devices devicegroups       # just those
```

## Group paths

`tools/elm-group-paths.sh` prints the full path of every device group, or every
website group with `--website`, one per line and sorted. It pages through groups
1000 at a time using `-C` for the total, and leaves out the root group (whose
path is empty). Useful for comparing group trees between portals.

```shell
# device groups on the default profile
tools/elm-group-paths.sh

# website groups on another portal
tools/elm-group-paths.sh --website -p prod

# what differs between two portals
diff <(tools/elm-group-paths.sh -p preprod) <(tools/elm-group-paths.sh -p prod)

# one file per portal: out/device-group-paths-<profile>.txt
tools/elm-group-paths.sh -p preprod -p prod -d out/
```

With several profiles and no `-d`, each line is prefixed with the profile name
and a tab.

## Every row, past 10,000

`tools/elm-page.py` fetches every row of a query: it pages 1,000 at a time until
a page comes back short, and prints one JSON record per line, each id once.

LM stops paging at 10,000 rows with no error. With `--by hour|day|month`, it
cuts `--from` to `--to` into pieces, fetches each on its own (`-F
startEpoch>:START,startEpoch<END`; `--field` for another time field), and
warns on stderr about any piece that reached 9,000 rows: that one was probably
cut short, so use a smaller `--by`. A busy portal can have 7,000 cleared alerts
in an hour.

```shell
tools/elm-page.py DeviceList -f id,displayName > devices.jsonl
tools/elm-page.py -p busy --by hour --from 2026-10-27 --to 2026-10-28 \
    AlertList -F cleared:true -f id,startEpoch | wc -l
```

## Swagger gaps

`tools/elm-swagger-gaps.py` runs every elm command once against a portal and
prints the fields LM returned that the swagger does not document, one
`COMMAND FIELD TYPE` per line. Ids a command needs come from the first record
of the list above it; `--seed deviceId=N` picks a device with more under it.
`--write` adds the gaps to `swagger.undocumented.json`, then `make` puts them
in `--info` and lets `-F` and `-f` take them. Only field names and types are
read, never printed values.

```shell
tools/elm-swagger-gaps.py -p sandbox --seed deviceId=1234            # report
tools/elm-swagger-gaps.py -p sandbox_manage --write && make           # record them
```

Run it after `make swagger`, and with a token that has more rights: it answers
more commands. Commands the portal has no records for cannot be checked; it
lists them on stderr.

## Host SDTs

`tools/elm-host-sdts.sh` lists the SDTs (scheduled downtime) affecting each host
in a list — including SDTs the host **inherits from a group**. Hosts are given
one display name per line (from a file, from stdin via `-`, or as arguments) and
are de-duplicated. Each host is resolved to a device id via `DeviceList`, then
`AllSDTListByDeviceId` (`/device/devices/{id}/sdts`) is queried — that endpoint
does the inheritance join server-side, returning device, instance, and applicable
group SDTs (and correctly excluding a group SDT scoped to a datasource/instance
the device doesn't have), so there is no manual cross-referencing.

```shell
# SDTs for one host
tools/elm-host-sdts.sh host1

# a list of hosts, one display name per line
tools/elm-host-sdts.sh hosts.txt

# from stdin
printf 'host1\nhost2\n' | tools/elm-host-sdts.sh -

# only currently-active SDTs, against another portal
tools/elm-host-sdts.sh -p prod --active hosts.txt
```

Example output (one aligned table per host):

```text
--- host1 ---
TYPE     ACTIVE  GROUP               HOST   INSTANCE  FROM                      TO                        DURATION  COMMENT
weekly   yes     -                   host1  -         2026-06-26 14:29:00 AEST  2026-06-26 15:29:59 AEST  1h        patch window
oneTime  no      Customers/acme/All  -      -         2026-06-26 18:55:22 AEST  2026-06-27 15:02:59 AEST  20h7m     change freeze
```

Each SDT fills only the scope column(s) it applies to — `GROUP` (full path, plus
the limiting datasource in brackets when scoped to one), `HOST`, or `INSTANCE` —
others show `-`. `TYPE` is the LM `sdtType`
(`oneTime`/`daily`/`weekly`/`monthly`/`monthlyByWeek`); `ACTIVE` is the
`isEffective` field (`yes` = suppressing alerts right now). `FROM`/`TO` are in the
**portal's** timezone (with abbreviation, e.g. `AEST`), not the local machine's.
Rows are sorted active-first, then by `FROM`. `--active` limits output to
currently-active SDTs; `--exact` switches host matching from contains
(`displayName~`) to exact (`displayName:`); `-p`/`--profile` selects the portal
(defaults to `config`). Requires `elm`, `jq`, and `column`.

## Portal matrix

`tools/portal-matrix.py` turns what elm prints for several profiles
(`elm -p a,b,c`, see "Several portals at once" in the main README) into one
row per item and one column per portal, so whichever portal is out of step
stands out. It reads elm's `-f jsonl`, `json` or `prettyjson` on stdin (so
`-f` can be left out) and needs no portal itself. `-k` names the field(s) that identify a row; without `-v` a cell
is ✓ where the portal has that row and — where it does not; with `-v` it holds
the value. Many more recipes, a script that builds a whole comparison page and one
that prints it as a PDF, are in
[examples/comparing-portals.md](../examples/comparing-portals.md).

```shell
# which portals have which contacts
elm -p prod,preprod,test -e contacts -f jsonl PortalInfo -f contacts \
  | tools/portal-matrix.py -k contacts.email

| contacts.email   | prod | preprod | test |
| ---------------- | :--: | :-----: | :--: |
| joe@example.com  |  ✓   |    ✓    |  ✓   |
| fred@example.com |  ✓   |    —    |  ✓   |

# role privileges that differ: one row per role and object, the operation in
# each cell (objectId is left out: it holds portal-specific ids)
elm -p prod,preprod,test -e privileges -f jsonl RoleList \
    -f name,privileges.objectType,privileges.objectName,privileges.operation -s0 \
  | tools/portal-matrix.py -k name,privileges.objectType,privileges.objectName -v privileges.operation -d

# the critical datasources, one name per line in critical.txt, by checksum
while read -r ds; do
  elm -p prod,preprod,test -f jsonl DatasourceList -F "name:$ds" -f name,checksum
done < critical.txt | tools/portal-matrix.py -k name -v checksum -m
```

- Without `-k`: when each portal returns one record (`PortalInfo`, a `...ById`),
  one row per field with each portal's value, so settings line up side by
  side (`-v` picks the fields); otherwise every field together identifies a
  row.
- `-d` keeps only the rows where some portal differs or is missing. Use it
  instead of elm's own `-d`: that drops rows a portal shares with all the
  others, and a portal left with no rows would vanish from the table, hiding
  what it lacks.
- `-m` adds a `same` column (✓ / ✗) after the portals and keeps every row:
  the full table for a wiki page.
- `-t` adds a `total` column: each row's numbers summed across the portals
  (for counts such as `-C` totals; blank where a row is not all numbers).
- `-c account_name` heads the columns with the account names rather than your
  profile names, for readers who know the portals that way. It is refused
  when two profiles point at one account, since their rows would merge.
- `--min 2` leaves out rows found on only one portal, such as a customer's
  users or roles, which are expected to be there alone. The summary says how
  many were left out. `--min N` raises the bar to N portals.
- `-o a,b,c` puts the columns in that order of profiles, whichever `-c`
  heads them. Without it they come in the order the portals first appear,
  which can differ from table to table when a portal is missing a row. A
  listed portal that sent no rows still gets a column (every row missing
  there), headed by its profile name. Without `-o`, input from only one
  portal is refused, since there is nothing to compare it with.
- Markdown (GitHub Flavored) by default; `--csv` for a spreadsheet.
- `--tick`, `--cross` and `--missing` change the marks, e.g.
  `--tick :true: --cross :false:` for a wiki that renders those. In a terminal
  the marks are coloured (green ✓, red ✗ and —); piped, redirected or with
  `NO_COLOR` set, they are plain.
- Exit status like `diff`: 0 when every row is the same on every portal, 1
  when any differs, 2 on bad input. A one-line summary goes to stderr.

## Comparison page

`tools/elm-compare-portals.sh` runs a set of comparisons on several portals
and writes one Markdown page: a Summary table first (each section, linked, with
its result in short: "12 of 40 differ", "none of 26 differ", "9 found"), then a
section per area (sizes, account settings, contacts, roles and privileges,
users, alerting, your standard device groups and their properties, root group
properties, collectors, critical LogicModules, other LogicModules, SysOID
maps), each a `portal-matrix.py` table, then lists per portal of things to fix.
Only what differs is shown; a section where all portals agree says how many
rows it compared ("No differences: 31 rows the same on 4 portals"), and one
whose query found nothing says "Nothing to compare". Sizes are always in full,
with a total.

```shell
DEVICE_GROUPS='Standards,Templates' \
  tools/elm-compare-portals.sh prod,preprod,test critical.txt > differences.md 2> differences.log
```

- LogicModule cells show the version as a date (the latest is the newest copy)
  and the checksum's first 6 characters: the same date with another checksum
  is a local edit.
- `critical.txt` (optional) lists module names to compare, one per line: a
  datasource by that name, else a PropertySource, ConfigSource, EventSource
  or TopologySource (the table says which),
  two rows each, the version (date and checksum) and the AppliesTo, the part
  most often changed on one portal; [examples/comparing-portals.md](../examples/comparing-portals.md)
  shows how to rank them from `PortalInfo`.
- Hardcoded devices lists every module and device group whose AppliesTo
  picks devices by `system.deviceId`, and every module that picks them by
  `system.hostname`, `system.displayname` or `system.ips` with `==`, with the
  values on each portal, whether or not the portals agree: a to-do list for
  replacing them. Commented-out text, a disabled AppliesTo (`false()`) and
  groups by name (maintenance windows) are not counted.
- SysOID maps: the categories each SNMP sysOID gives a device, where they
  differ. Many AppliesTo test categories, so a map that differs changes which
  modules a device gets.
- Clean-up, per portal: unused LogicModules (a count per type), active API
  tokens unused for `STALE_DAYS` (default 90) days, users suspended on one
  portal but active on another, users who have never logged in, and how many
  have not logged in for 90 days to a year, 1 to 2 years and over 2 years (a
  count only). The token and user lists name people, like the contacts.
- `DEVICE_GROUPS` names the top-level device groups to compare,
  comma-separated (each with everything under it): the groups themselves and
  their custom properties; unset, both sections are skipped. **Quote it** in single quotes: zsh and bash read `~name` as a home
  directory, so an unquoted `~admin` errors or becomes a path. The script
  refuses an entry that has already become a path.
- `FULL=1` shows the smaller areas in full, with a `same` column.
- Users, roles, alerting, integrations, collector groups and LogicModules
  that only one portal has (a customer's own) are left out, counted per
  portal under each table. `MIN=1` shows them; `MIN=3` keeps only what at
  least three portals have.
- `MATRIX_OPTS` is passed to every `portal-matrix.py`, e.g.
  `'-c account_name --tick :true: --cross :false:'` for a wiki.
- Progress and each table's summary go to stderr.

## PDF report

`tools/report-pdf.sh FILE.md [OUT.pdf]` turns any Markdown page into a PDF:
pandoc to HTML, weasyprint to PDF, styled by `tools/report.css` (A4 landscape,
small font, header rows repeated on each page, page numbers, the Summary
with page numbers and clickable links, headings as bookmarks). It keeps the
HTML beside the PDF: one self-contained file, styles and logo inside, that
opens in any browser.

```shell
brew install pandoc weasyprint
tools/report-pdf.sh differences.md                                  # differences.pdf and .html
LOGO=~/.config/logicmonitor/logo.png tools/report-pdf.sh differences.md   # your logo on every page
```

`LOGO` takes a PNG, JPEG or SVG; keep it outside the repo. Without weasyprint
it writes the HTML instead: print that from a browser.

## Module updates

`tools/elm-module-updates.py` lists LogicModules that need attention — by
default, **DataSources** that are LM official (`originStatus` `CORE` or
`DEPRECATED`), **not** customised locally, and either upgradable **or
deprecated** — split into two sections, *not in use* then *in use*, each sorted
**most out of date first**. Deprecated modules are included because they can
never be upgraded (they are replaced by a different module on LM's timetable),
so requiring an upgrade would hide the ones that most need looking at: in one
test portal that was 371 installed deprecated datasources, 88 of them in use.
`--status CORE` drops them again, and says how many it dropped.
`-t`/`--type` switches to any other module type, several comma-separated, or
`ALL` — the same single call already carries propertysources, configsources,
eventsources, logsources, topologysources, SNMP sysOID maps and appliesTo
functions, so other types cost nothing extra; with more than one type each
section gets a table per type.

It costs **one API call** regardless of portal size: `elm V4Metadata`
(`GET /setting/logicmodules/metadata`), the feed behind the portal's module
Toolbox and the Exchange. That one response carries every installed module *and* everything
installable from the Exchange, with per-module `installationStatuses`
(`IS_INSTALLED`, `CAN_UPGRADE`, `IS_CUSTOMIZED`, `CAN_INSTALL`), `originStatus`,
`isInUse`, the installed `originVersion`, and `originPublishedAtMS`.

```shell
# the default report: official, uncustomised, upgradable datasources
tools/elm-module-updates.py

# another portal, saved as Markdown
tools/elm-module-updates.py -p prod > module-updates.md

# flat CSV of both sections, with status / in_use / customised / upgrade
tools/elm-module-updates.py --csv

# the running order: least risky first, work down the list
tools/elm-module-updates.py --devices

# other module types — one, several, or all
tools/elm-module-updates.py -t PROPERTYSOURCE
tools/elm-module-updates.py -t DATASOURCE,PROPERTYSOURCE
tools/elm-module-updates.py -t ALL

# widen the selection
tools/elm-module-updates.py --status ALL --include-customised
tools/elm-module-updates.py --include-current      # up-to-date ones too
```

Example output (trimmed):

```text
## Not in use (746)

| published | age | version | id  | name                | group | instances |
|---|---|---|---|---|---|---|
| 2017-06-06 | 9.3 | 1.1.0 | 877 | HP_MSA_GlobalStatus |       | 0         |
| 2017-11-27 | 8.8 | 1.4.0 | 544 | AWS_SQS             |       | 0         |

## In use (106)

| published | age | version | id | name           | group | instances |
|---|---|---|---|---|---|---|
| 2018-07-09 | 8.2 | 2.0.0 | 28 | NetSNMPdiskIO- | Disks | 767       |
```

With `-t ALL` (or any comma list) each section is split by type instead:

```text
## Not in use (884)

### DATASOURCE (746)
...
### PROPERTYSOURCE (48)
...
```

**How the ordering works, and what it does not tell you.** LM exposes an
`upgradeableRegistryId` pointing at the newer registry entry but no v3 endpoint
resolves it, so the version you would upgrade *to* is not available. Ranking is
therefore by how old the version you are **running** is — `originPublishedAtMS`
ascending — and `version`/`age` describe the installed version, not the
available one. Registry publish timestamps only begin around 2017-05, so
anything older bunches up at that floor and cannot be ranked against its peers;
a handful of modules carry no publish date at all and are listed last.
**With `--devices` the report is a running order, least risky first.** That is
the main way to use it: work down the list, doing the safe changes before the
ones that can hurt, with age breaking ties so equally-risky modules come
oldest-first. Without `--devices` the order falls back to most out of date
first, because the risk score cannot be trusted without a device count. There
is no sort option — these are the only two orderings that mean anything.

The device lookups are **not capped by default** (`--max-device-calls 0`): the
full list is worth waiting for. Only **in-use** modules are looked up, which is
what makes that practical — a module nothing is collecting has no history to
lose, so its risk is already near zero however many devices its appliesTo
matches, and the lookup cannot change where it lands in the order. On one test
portal that is 186 lookups rather than 1196, minutes rather than half an hour,
for the same running order. The estimate is printed before it starts.

A **risk** column scores 0-10, combining how much breaks with how likely that
is.

*Consequence* is breadth and depth, both log-scaled, with breadth counting
about twice depth — so 1 instance on 1000 devices outranks 1000 instances on 1
device. That ordering is deliberate: LogicMonitor's worst documented outcome,
an AppliesTo change that stops a module applying, destroys history *per
device*, and alert storms scale with devices too. Depth is the volume of
history at stake on one host, so it carries half the weight rather than none.

*Likelihood* is age: every year behind adds 0.15. The further behind you are,
the more released change is folded into a single jump, and the more chance it
contains a renamed datapoint, restructured Active Discovery or an AppliesTo
change. Age is a **proxy for the size of the diff, not a measure of it** — the
API cannot tell us the target version, let alone what changed on the way — so
it is weighted modestly: at most ~1.4 of the 10. A nine-year-old module on one
device still scores 2.3, while a six-month-old one on 300 devices scores 8.0.

All three inputs stay in their own columns, so the score is auditable, and the
coefficients are a one-line change. Breadth uses devices actually collecting
where known, falling back to devices applied; with no device count the
consequence half rests on instances alone, and the legend says so.

**Instances are not devices.** For datasources and configsources the usage
column counts *instances* — discovered objects — and the feed has no device
count for them at all. `--devices` adds two more columns at the cost of one
`AssociatedDeviceListByDataSourceId` call per module: `devices` (how many the
module's appliesTo matches) and `active` (how many of those are actually
collecting, from `hasActiveInstance`). The three genuinely differ — one module
here collects **2 instances**, applies to **1205 devices**, and is collecting on
**2** of them — so none of them is a substitute for the others. A trailing `+`
on `active` in the Markdown table means the module applies to more than 1000
devices, the API's per-page cap, so the count is a floor. `--csv`/`--json` keep
`active` a plain number and carry that caveat in a separate `active_capped`
column, so the column stays sortable. `--max-device-calls` (default 100)
refuses a run that would make too many calls; narrow it with `--tag`, `-t` or
`--status` first.

**Tags** come from the module itself and are shown in full. `--tag
linux,windows` keeps modules carrying at least one of the given tags, which is
the easy way to scope both a report and a change: 3303 of 3906 installed
modules in one test portal are tagged, across 1383 distinct tags.

The usage column is **not one field**: `associatedHostsCount` is hard-wired to
`0` for DataSources and ConfigSources, so those use `associatedInstancesCount`,
while every other type has a real host count and appliesTo functions use
`useInModulesCount`. The Markdown column is therefore headed with its unit —
`instances`, `hosts` or `modules` — and `--csv`/`--json` carry both a `usage`
number and a `usage_of` label so the schema stays stable. A module can be in use
with a count of `0`. "In use" is LM's own `isInUse` flag: something
references the module, not that anyone reads the data. `--portal NAME` turns each module name into a link
to that module in My Module Toolbox. The REST API exposes no UI link, but
the feed supplies both halves of one: `model` (`exchangeDataSources`,
`exchangePropertySources`, …) is the toolbox path segment and `id` is the
module, so a single template covers every module type
(`.../santaba/uiv4/modules/toolbox/{model}/edit/{id}`) — override it with
`--url-template` if your portal differs. The subdomain is **not** auto-detected
on purpose: the only ways to get it out of elm are `-f api`, which also prints
the Authorization header, and `-vv`, which prints a truncated access key
fingerprint — neither is something a tool should capture just to build a URL.

A **status** column (the module's `originStatus`) appears in the Markdown report
whenever the selection contains more than one — with `--status ALL`, say, or a
deprecated listing. When every row has the same status the column is dropped and
the `Selected:` line above the table names it instead, the same way `type` is
dropped from a single-type report. `--csv`/`--json` always carry it.

The run summary says how many of the matches are deprecated, and points at
[LogicMonitor's deprecated LogicModules
list](https://www.logicmonitor.com/support/logicmodules/about-logicmodules/deprecated-logicmodules)
for the replacement module and end-of-support date, which are not in the API.
`--status DEPRECATED` on its own lists only those.

`-p`/`--profile` selects
the portal (default `config`), or `-c`/`--config` takes a full path to an
`.ini`; `--json` emits the report rows instead of tables. **This report cannot
be produced by elm alone:** `V4Metadata` takes no `-F`, and the `-S` it does
accept is silently ignored by that endpoint (elm sends it as a query param the
API drops), so row selection and ordering have to happen client-side — here, or
in `jq`. The same legend is
printed at the foot of every Markdown report. Upgrading is done in the portal —
elm is read-only.

## Change advice

`tools/elm-change-advice.py` drafts the change notice for a LogicModule
upgrade — what is changing, when, who is affected, what to expect and what
happens if it goes wrong — with the impact filled in from the live portal
instead of guessed. It pairs with the [module updates](#module-updates) report:
that one tells you what needs upgrading, this one writes the notice.

**It drafts only.** Nothing is sent, no mail is configured, no ticket is
raised, and it never performs the upgrade it describes. The notice goes to
stdout for a human to read, edit and send.

```shell
# straight from the update report
tools/elm-module-updates.py --csv | head -20 > batch.csv
tools/elm-change-advice.py --date 2026-10-02 --from batch.csv

# or by id, all three formats at once
tools/elm-change-advice.py --date 2026-10-02 --window '19:00-20:00 AEST' \
  --id 28,107 --ref CHG0012345 --contact monitoring@example.com --format all
```

`--format` picks the shape: `email` (default — plain text wrapped to 72
columns with a suggested subject line), `itsm` (field-per-line for a change
record: summary, risk, impact, implementation plan, backout plan, test plan),
`md` (Markdown for a wiki page or ticket), or `all`.

Filled in from the API: module names, installed versions and publish dates,
collection method and interval, whether each module is locally customised or
deprecated, the instances actually collected, and the devices each module
applies to. Left to you as `<ANGLE BRACKET>` placeholders so an unedited draft
is obviously unfinished: the window, approver, change reference and contact.

**Give it a shortlist, not a whole report.** The notice is for the modules you
are actually changing on the day. Piping an unnarrowed
`elm-module-updates.py --json` in means a device lookup for every match — two
API calls each — so `--max-device-calls` (default 100) refuses the run and says
how to narrow it. Filter the report first (`--tag`, `-t`, `--status`), name the
modules with `--id`, or pass `--no-devices` to skip the lookups entirely.

**Devices are named under the module they affect**, not pooled into one list at
the end: what a reader needs is who is hit by this change to *this* module.
They are named only when there are few enough to be worth reading —
`--list-devices-under N`, default 10 — and past that the count alone stands.
Raise it to name more (`--list-devices-under 50`), or pass `0` to never name
them.

**Two counts, never merged.** "Collected" is real instances; "applies to" is
the appliesTo match, which can be far larger — one module here collects 2
instances but applies to 1205 devices. The device names come from
`AssociatedDeviceListByDataSourceId`, which caps at 1000 rows per page, so the
count comes from `-C` (LM's true total) while the names are treated as a
sample; The names are treated as a sample when
that cap bites.

**Ids are only unique within a type.** In one test portal 329 ids belonged to
several types at once and id 28 to six of them, so a bare `--id 28` means
"`--type`'s id 28" (default `DATASOURCE`) and anything else needs `TYPE:ID`,
e.g. `TOPOLOGYSOURCE:28`. An id that exists under a different type is skipped
with a message naming the types that do have it. The `--csv`/`--json` output of
`elm-module-updates.py` always carries a `type` column for exactly this reason,
so `--from` is never ambiguous.

`--portal NAME` links each module to itself in the portal, exactly as in the
[module updates](#module-updates) report and with the same `--url-template`
override: a Markdown link on the module name in `md`, and the URL on its own
line beneath each module in `email` and `itsm`, since plain text has no inline
links. Worth setting — the point of the notice is that someone reads it and
goes and looks.

Each module carries its **locator** (e.g. `FJJGMW`), the LogicMonitor Exchange
lookup key. The API does not expose the version an upgrade goes *to*, so the
implementation plan's first step is to look each module up by locator, read the
target version and review the diff — that is the step that establishes what is
actually changing.

**What to expect** is taken from LogicMonitor's own
[LogicModule Updates](https://www.logicmonitor.com/support/logicmodules/about-logicmodules/keeping-your-datasources-up-to-date)
page rather than invented, and the notice cites it. It names the case an
approver most needs to hear and would not otherwise be told: historical data
can be lost **permanently** — when a datapoint is renamed or removed, when
Active Discovery rediscovers instances under new names, or when an AppliesTo
change stops the module applying to a device even temporarily, which discards
all history for that module on those devices. Thresholds set at device or
device group level survive; anything set on the module itself does not.

The backout plan follows what is in scope. An unmodified official module is a
published registry version, so the plan is to reinstall the version listed
against it — no export needed, and the notice carries that version number for
exactly this reason. Only **locally customised** modules get the "export this
first" step, named individually, because their content exists nowhere but the
portal and reinstalling a published version will not bring the local edits back.

Risk is derived, not asserted, and `--risk` overrides it: a **deprecated**
module makes it High (it cannot be upgraded at all — it is replaced by a
different module on LM's timetable, so the change is a migration), a locally
customised module makes it Medium (upgrading overwrites the local edits), and a
wide blast radius is called out with the numbers behind it.
