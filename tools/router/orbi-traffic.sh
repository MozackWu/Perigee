#!/bin/sh
# orbi-traffic v1 - how much each home device sends and receives.
#
#   sh orbi-traffic.sh status          read-only
#   sh orbi-traffic.sh start           start the collector (background)
#   sh orbi-traffic.sh stop            end it; what was counted stays
#   sh orbi-traffic.sh report          read-only: today per device
#   sh orbi-traffic.sh report hour     read-only: the hour now running
#   sh orbi-traffic.sh report full     as "report", with whole hardware
#                                      addresses and the last home address
#   sh orbi-traffic.sh install         copy to /etc/orbi-traffic and start at
#                                      every boot; history then goes to flash
#   sh orbi-traffic.sh uninstall       no longer started at boot (history stays)
#
# Where the numbers come from: the router's connection table (conntrack) keeps
# a byte count per connection, and on this router those counts include the
# traffic that the hardware acceleration carries (measured: a 50 MB
# download read 52.1 MB, headers included). So nothing is added to the
# firewall and no setting is changed. Every 5 s the collector lists the
# connections and adds what each one has grown since the last look to the
# device on the home side of it (by hardware address).
#
# Why every 5 s and no "connection ended" events: a connection that has ended
# stays in the table with its final counts for at least 10 s (a reset TCP
# connection; 120 s after a normal close, 60 s for UDP, 30 s for ping), so a
# look every 5 s sees every connection once more after its last byte. The
# event listener (conntrack -E) was tried on the router and dropped: written
# to a file its output arrived late or not at all, and a late event would have
# been counted twice.
#
# A connection that leaves through the internet port counts as internet
# (up/down); one between two home devices, or to the router itself, counts as
# local. Per device and hour it also keeps: connections opened towards the
# internet, how many different outside addresses they went to, connections to
# a short list of ports that malware likes, and connections that came in from
# outside.
#
# What is stored: numbers per device and hour, day and month. The outside
# addresses of the running hour are held in RAM only, to count them, and are
# dropped when the hour ends. No address of any outside host is ever stored.
#
# Files: working state in /tmp/orbi-traffic (RAM). History in "data" under it,
# so a copy run from /tmp keeps everything in RAM and a reboot removes it; only
# a copy installed in /etc/orbi-traffic would write history to flash (once an
# hour, appended).
export LC_ALL=C
PATH=/usr/sbin:/usr/bin:/sbin:/bin:$PATH
# local test only: stand-in commands first
[ -z "${ORBI_TEST_BIN:-}" ] || PATH=$ORBI_TEST_BIN:$PATH
HERE=$(cd "$(dirname "$0")" && pwd)
SELF=$HERE/$(basename "$0")
RUN=${ORBI_TRAF_RUN:-/tmp/orbi-traffic}
ETC=${ORBI_TRAF_ETC:-/etc/orbi-traffic}
RCLINK=${ORBI_TRAF_RCLINK:-/etc/rc.d/S99zzy-orbi-traffic}
INIT=${ORBI_TRAF_INIT:-/etc/init.d/orbi-traffic}
TICK=${ORBI_TRAF_TICK:-5}
case "$TICK" in ''|*[!0-9]*|0) TICK=5 ;; esac
LOOPS=${ORBI_TRAF_LOOPS:-0}
ROOT=${ORBI_TRAF_ROOT:-}
CLOCK=${ORBI_TRAF_CLOCK:-}
if [ -n "${ORBI_TRAF_DATA:-}" ]; then DATA=$ORBI_TRAF_DATA
elif [ "$HERE" = "$ETC" ]; then DATA=$ETC/data
else DATA=$RUN/data
fi
HOMEIF="br-lan br-guest"
HCAP=${ORBI_TRAF_HCAP:-3000}   # outside addresses counted per device and hour, at most
KEEPH=8             # days of hourly records
KEEPD=400           # days of daily records
KEEPM=36            # months of monthly records
NEIGH_TTL=21600     # an address is remembered for a device this long (s)
NEIGH_EVERY=6       # who-is-who is read again every this many looks
PAGE=${ORBI_TRAF_PAGE:-/tmp/orbi-skin-run/traffic_meter.htm /tmp/orbi-skin-run/traffic_meter_cable.htm}   # the skin's RAM copies of the stock traffic page (the firmware has two; the menu opens one of them)
NAMES=${ORBI_TRAF_NAMES:-/tmp/AttachDevice}                   # the firmware's list of attached devices (names, network)
DEVLIST=${ORBI_TRAF_DEVLIST:-/tmp/devices}                    # the admin UI's list (names the owner gave)
LEASES=${ORBI_TRAF_LEASES:-/tmp/dhcp.leases}                  # host names from the address hand-out
PUB_EVERY=${ORBI_TRAF_PUB:-12}      # the page's data line is rewritten every this many looks
SAVE_EVERY=${ORBI_TRAF_SAVE:-120}   # the running hour is saved every this many looks (a power cut loses less)

now() { if [ -n "$CLOCK" ]; then cat "$CLOCK"; else date +%s; fi; }
hkey() { date -d "@$1" +%Y%m%d%H; }
dkey() { date -d "@$1" +%Y%m%d; }

log() {
    echo "$(date '+%m-%d %H:%M:%S') $*" >> "$RUN/log"
    if [ "$(wc -c < "$RUN/log" 2>/dev/null || echo 0)" -gt 32768 ]; then
        tail -n 100 "$RUN/log" > "$RUN/log.new" && cat "$RUN/log.new" > "$RUN/log"
        rm -f "$RUN/log.new"
    fi
}
rundir() { mkdir -p "$RUN/n" "$DATA" 2>/dev/null && chmod 700 "$RUN" "$DATA" 2>/dev/null; }

running_pid() {
    p=$(cat "$RUN/pid" 2>/dev/null)
    case "$p" in ''|*[!0-9]*) return 1 ;; esac
    tr '\0' ' ' < "/proc/$p/cmdline" 2>/dev/null | grep -q 'orbi-traffic.sh keep' || return 1
    echo "$p"
}

# the port the internet is reached through (plain interface names only)
wan_dev() {
    ip -4 route show default 2>/dev/null | awk '{ for (i = 1; i < NF; i++) if ($i == "dev") { print $(i + 1); exit } }' | grep -x '[A-Za-z0-9_.-]*' | head -n 1
}

# ---------------------------------------------------------------- who is who
# $RUN/self   the router's own addresses
# $RUN/net4   the home networks (address, prefix length)
# $RUN/ipmac  address -> hardware address of a home device (address, mac, when seen)
gather() {
    { ip -4 addr show 2>/dev/null; ip -6 addr show 2>/dev/null; } |
        awk '($1 == "inet" || $1 == "inet6") { sub(/\/.*$/, "", $2); print $2 }' > "$RUN/self"
    : > "$RUN/net4"
    for i in $HOMEIF; do
        ip -4 addr show dev "$i" 2>/dev/null | awk '$1 == "inet" { split($2, a, "/"); if (a[2] ~ /^[0-9]+$/) print a[1], a[2] }' >> "$RUN/net4"
    done
    { ip -4 neigh show 2>/dev/null; ip -6 neigh show 2>/dev/null; } | awk -v L="$HOMEIF" -v T="$1" '
        BEGIN { n = split(L, a, " "); for (i = 1; i <= n; i++) ok[a[i]] = 1 }
        { dev = ""; mac = ""
          for (i = 2; i < NF; i++) { if ($i == "dev") dev = $(i + 1); if ($i == "lladdr") mac = tolower($(i + 1)) }
          if ((dev in ok) && mac ~ /^[0-9a-f][0-9a-f](:[0-9a-f][0-9a-f])+$/ && $1 ~ /^[0-9a-fA-F:.]+$/) print $1, mac, T }' > "$RUN/neigh.now"
    [ -f "$RUN/ipmac" ] || : > "$RUN/ipmac"
    # a quiet device drops out of the neighbour table before its connections
    # end, so an address stays with its device for a while
    awk -v T="$1" -v TTL="$NEIGH_TTL" '
        M == "old" { if (T >= $3 && T - $3 <= TTL) { m[$1] = $2; t[$1] = $3 } next }
        { m[$1] = $2; t[$1] = $3 }
        END { for (k in m) print k, m[k], t[k] }' M=old "$RUN/ipmac" M=new "$RUN/neigh.now" > "$RUN/ipmac.new" &&
        mv "$RUN/ipmac.new" "$RUN/ipmac"
}

# ---------------------------------------------------------------- one look
# The look itself, in Lua (part of the stock firmware).
write_look() {
    cat > "$RUN/look.lua" <<'LUA'
-- One look at the connection table. Arguments: first-look flag, time now,
-- seconds since the last look, cap of outside addresses per device, the
-- internet port's byte counters now (received, sent) and at the last look,
-- and the working directory. Reads self, ipmac, net4, flows, cur, hosts,
-- ports, devs and snap there; writes the new flows, cur, ports, devs, live
-- and last into n/ and moves them in place only at the very end.
local BASE = arg[1] == "1"
local NOW, SECS, HCAP = tonumber(arg[2]), tonumber(arg[3]), tonumber(arg[4])
local WRX, WTX, PRX, PTX = tonumber(arg[5]), tonumber(arg[6]), tonumber(arg[7]), tonumber(arg[8])
local R = arg[9]
local fmt = string.format

local function each(name, fn)
    local f = io.open(R .. "/" .. name, "r")
    if not f then return end
    for l in f:lines() do fn(l) end
    f:close()
end

local self, home, nets = {}, {}, {}
local prev, acc, known, cyc, act, cn, lip = {}, {}, {}, {}, {}, {}, {}
local hs, hc, newhosts = {}, {}, {}
local pc, pn = {}, {}
local df, dl, di = {}, {}, {}
local unk = 0
local rk = {}
for p in ("23 25 135 137 138 139 445 1433 2323 3389 5555 5900 6667 7547 37215 52869"):gmatch("%d+") do rk[p] = true end

local function ipnum(a)
    local o1, o2, o3, o4 = a:match("^(%d+)%.(%d+)%.(%d+)%.(%d+)$")
    if not o1 then return nil end
    return ((o1 * 256 + o2) * 256 + o3) * 256 + o4
end
-- inside one of the home networks
local function innet4(a)
    local x = ipnum(a)
    if not x then return false end
    for i = 1, #nets do
        local n = nets[i]
        if math.floor(x / n[2]) == math.floor(n[1] / n[2]) then return true end
    end
    return false
end
-- an address that never leaves the home: link-local, multicast, broadcast, or inside a home network
local function inlan(a)
    if a:find(":", 1, true) then return a:find("^fe[89ab]") ~= nil or a:sub(1, 2) == "ff" end
    local x = ipnum(a)
    if x and x >= 3758096384 then return true end
    return innet4(a)
end
local function add(m, f, v)
    if v == 0 then return end
    local a = acc[m]
    if not a then a = { wu = 0, wd = 0, lt = 0, lr = 0, nc = 0 }; acc[m] = a end
    local c = cyc[m]
    if not c then c = { wu = 0, wd = 0, lt = 0, lr = 0, nc = 0 }; cyc[m] = c end
    a[f] = a[f] + v; c[f] = c[f] + v; act[m] = true
end
-- the home address a device was last seen with; an IPv4 one is kept over an IPv6 one
local function seen(m, a) if not lip[m] or lip[m]:find(":", 1, true) then lip[m] = a end end
local function host(m, h)
    local s = hs[m]
    if not s then s = {}; hs[m] = s; hc[m] = 0 end
    if s[h] then return end
    if hc[m] >= HCAP then return end
    s[h] = true; hc[m] = hc[m] + 1; newhosts[#newhosts + 1] = m .. " " .. h
end
local function port(m, kind, p)
    if not p:find("^%d+$") then p = "0" end
    local g = m .. " " .. kind
    local k = g .. " " .. p
    if not pc[k] then
        if (pn[g] or 0) >= 20 then k = g .. " 0" else pn[g] = (pn[g] or 0) + 1 end
    end
    pc[k] = (pc[k] or 0) + 1
end
local function open(m) cn[m] = (cn[m] or 0) + 1 end

-- x1 = bytes the opener sent, x2 = bytes it received, since the last look
local function account(s1, d1, dp1, s2, sp2, x1, x2, isnew)
    if self[s1] and self[d1] then return end                    -- inside the router
    if self[s1] then                                            -- the router opened it
        local m = home[d1]
        if m then add(m, "lr", x1); add(m, "lt", x2); return end
        if inlan(d1) then return end
        add("router", "wu", x1); add("router", "wd", x2); if isnew then add("router", "nc", 1) end
        open("router")
        return
    end
    local a = home[s1]
    if a then
        seen(a, s1)
        if self[d1] or self[s2] then add(a, "lt", x1); add(a, "lr", x2); return end
        local b = home[s2] or home[d1]
        if b then add(a, "lt", x1); add(a, "lr", x2); if b ~= a then add(b, "lr", x1); add(b, "lt", x2) end return end
        if inlan(d1) then add(a, "lt", x1); add(a, "lr", x2); return end
        add(a, "wu", x1); add(a, "wd", x2)
        open(a)
        if isnew then
            add(a, "nc", 1); host(a, d1)
            if rk[dp1] then port(a, "R", dp1) end
        end
        return
    end
    -- opened from outside the home, or by a home address that no device is known for
    local b = home[s2]
    if b then
        seen(b, s2)
        if inlan(s1) then add(b, "lr", x1); add(b, "lt", x2); return end
        add(b, "wd", x1); add(b, "wu", x2)
        open(b)
        if isnew then port(b, "I", sp2) end
        return
    end
    if inlan(s1) then
        if self[d1] or self[s2] or inlan(d1) then return end
        if innet4(s1) then unk = 1 end
        add("unknown", "wu", x1); add("unknown", "wd", x2); if isnew then add("unknown", "nc", 1) end
        open("unknown")
        return
    end
    if self[s2] or self[d1] then
        add("router", "wd", x1); add("router", "wu", x2)
        open("router")
        if isnew then port("router", "I", dp1) end
        return
    end
    add("_un", "wu", x1 + x2)
end

each("self", function(l) local a = l:match("^(%S+)"); if a then self[a] = true end end)
each("ipmac", function(l) local a, m = l:match("^(%S+) (%S+)"); if a then home[a] = m end end)
each("net4", function(l)
    local a, p = l:match("^(%S+) (%d+)")
    local x = a and ipnum(a)
    if x then nets[#nets + 1] = { x, 2 ^ (32 - p) } end
end)
if not BASE then
    each("flows", function(l)
        local k, a, b = l:match("^(%S+) (%S+) (%S+)")
        if k then prev[k] = { tonumber(a) or 0, tonumber(b) or 0 } end
    end)
end
each("cur", function(l)
    local m, wu, wd, lt, lr, nc = l:match("^(%S+) (%S+) (%S+) (%S+) (%S+) (%S+)")
    if m then
        acc[m] = { wu = tonumber(wu) or 0, wd = tonumber(wd) or 0, lt = tonumber(lt) or 0, lr = tonumber(lr) or 0, nc = tonumber(nc) or 0 }
        known[m] = true
    end
end)
each("hosts", function(l)
    local m, h = l:match("^(%S+) (%S+)")
    if m then
        local s = hs[m]
        if not s then s = {}; hs[m] = s; hc[m] = 0 end
        if not s[h] then s[h] = true; hc[m] = hc[m] + 1 end
    end
end)
each("ports", function(l)
    local m, kind, p, c = l:match("^(%S+) (%S+) (%S+) (%S+)")
    if m then
        local g = m .. " " .. kind
        local k = g .. " " .. p
        if not pc[k] then pn[g] = (pn[g] or 0) + 1 end
        pc[k] = tonumber(c) or 0
    end
end)
each("devs", function(l)
    local m, a, b, ip = l:match("^(%S+) (%S+) (%S+) (%S+)")
    if m then df[m] = a; dl[m] = b; di[m] = ip end
end)

-- the table: one connection per line, words of the form name=value; the first
-- src, dst, sport, dport and bytes are the opener's side, the second the reply
local nfl, n1, n2 = 0, {}, {}
each("snap", function(l)
    local pr = l:match("^%S+%s+(%d+)%s")
    if not pr then return end
    local s1, d1, sp1, dp1, s2, d2, sp2, b1, b2
    local ns, nd, nsp, ndp, nb, ex = 0, 0, 0, 0, 0, ""
    for k, v in l:gmatch(" (%a+)=(%S+)") do
        if k == "src" then ns = ns + 1; if ns == 1 then s1 = v elseif ns == 2 then s2 = v end
        elseif k == "dst" then nd = nd + 1; if nd == 1 then d1 = v elseif nd == 2 then d2 = v end
        elseif k == "sport" then nsp = nsp + 1; if nsp == 1 then sp1 = v elseif nsp == 2 then sp2 = v end
        elseif k == "dport" then ndp = ndp + 1; if ndp == 1 then dp1 = v end
        elseif k == "bytes" then nb = nb + 1; if nb == 1 then b1 = tonumber(v) or 0 elseif nb == 2 then b2 = tonumber(v) or 0 end
        elseif nb == 0 and (k == "type" or k == "code" or k == "id") then ex = ex .. "," .. k .. "=" .. v
        end
    end
    if ns < 2 or nd < 2 or nb < 2 then return end
    sp1 = sp1 or ""; dp1 = dp1 or ""; sp2 = sp2 or ""
    local key = pr .. "|" .. s1 .. "|" .. d1 .. "|" .. sp1 .. "|" .. dp1 .. ex
    if n1[key] then return end
    nfl = nfl + 1
    local x1, x2, isnew
    local p = prev[key]
    if BASE then x1, x2, isnew = 0, 0, false
    elseif p then
        x1 = b1 - p[1]; x2 = b2 - p[2]; isnew = false
        if x1 < 0 or x2 < 0 then x1, x2 = b1, b2 end
    else x1, x2, isnew = b1, b2, true
    end
    n1[key] = b1; n2[key] = b2
    account(s1, d1, dp1, s2, sp2, x1, x2, isnew)
end)

-- the internet port's own counters, to check the sum against
if not BASE and PRX and PTX and WRX and WTX and WRX >= PRX and WTX >= PTX then
    add("_port", "wd", WRX - PRX); add("_port", "wu", WTX - PTX)
end

local function sorted(t, more)
    local k, got = {}, {}
    for x in pairs(t) do k[#k + 1] = x; got[x] = true end
    if more then for x in pairs(more) do if not got[x] then k[#k + 1] = x end end end
    table.sort(k)
    return k
end
local function out(name, lines)
    local f = assert(io.open(R .. "/n/" .. name, "w"))
    if #lines > 0 then assert(f:write(table.concat(lines, "\n"), "\n")) end
    assert(f:close())
end

local t = {}
for k, v in pairs(n1) do t[#t + 1] = fmt("%s %.0f %.0f", k, v, n2[k]) end
out("flows", t)

t = {}
for _, m in ipairs(sorted(known, act)) do
    local a = acc[m] or { wu = 0, wd = 0, lt = 0, lr = 0, nc = 0 }
    t[#t + 1] = fmt("%s %.0f %.0f %.0f %.0f %.0f", m, a.wu, a.wd, a.lt, a.lr, a.nc)
end
out("cur", t)

t = {}
for _, k in ipairs(sorted(pc)) do t[#t + 1] = fmt("%s %d", k, pc[k]) end
out("ports", t)

t = { fmt("T %.0f %d %d", NOW, SECS, nfl) }
for _, m in ipairs(sorted(act, cn)) do
    if m:sub(1, 1) ~= "_" then
        local c = cyc[m] or { wu = 0, wd = 0, lt = 0, lr = 0 }
        t[#t + 1] = fmt("%s %.0f %.0f %.0f %.0f %d", m, c.wu, c.wd, c.lt, c.lr, cn[m] or 0)
    end
end
out("live", t)

local nd = 0
for m in pairs(act) do
    if m:find(":", 1, true) then
        if not df[m] then df[m] = fmt("%.0f", NOW); nd = nd + 1 end
        dl[m] = fmt("%.0f", NOW)
        local ip, old = lip[m], di[m]
        if ip and (not ip:find(":", 1, true) or not old or old == "-" or old:find(":", 1, true)) then di[m] = ip end
    end
end
t = {}
for _, m in ipairs(sorted(df)) do t[#t + 1] = fmt("%s %s %s %s", m, df[m], dl[m], di[m] or "-") end
out("devs", t)
out("last", { fmt("connections=%d unknown_src=%d new_devices=%d", nfl, unk, nd) })

if #newhosts > 0 then
    local f = assert(io.open(R .. "/hosts", "a"))
    assert(f:write(table.concat(newhosts, "\n"), "\n"))
    assert(f:close())
end
for _, n in ipairs({ "flows", "cur", "ports", "devs", "live", "last" }) do assert(os.rename(R .. "/n/" .. n, R .. "/" .. n)) end
LUA
}

# The traffic page of the admin UI (shown after the login only) reads one line
# of data. It is put into the skin's RAM copy of that page, when the skin is
# on and its page has the line; otherwise nothing happens. Device names and
# networks come from the firmware's own lists; what was seen is remembered in
# "names" next to the history, so a device that is away keeps its name.
write_pub() {
    cat > "$RUN/pub.lua" <<'LUA'
-- Writes the one data line of the traffic page. Arguments: working directory,
-- history directory, the page (the skin's RAM copy of the stock traffic page),
-- the firmware's list of attached devices, time now, seconds between looks,
-- the admin UI's device list, the address hand-out's list.
-- Everything that goes into the line is a number or is checked against a
-- narrow pattern first; names are escaped so that no markup can come out.
local R, D, PAGE, NAMES, NOW, TICK = arg[1], arg[2], arg[3], arg[4], tonumber(arg[5]) or 0, tonumber(arg[6]) or 5
local DEVS, LEASES = arg[7] or "", arg[8] or ""
local MARK = 'id="orbi-traffic-data"'
local pf = io.open(PAGE, "r")
if not pf then os.exit(0) end
local page = pf:read("*a"); pf:close()
if not page or #page < 1000 or not page:find(MARK, 1, true) then os.exit(0) end

local fmt = string.format
local function each(path, fn)
    local f = io.open(path, "r")
    if not f then return end
    for l in f:lines() do fn(l) end
    f:close()
end
local function who(m) return m and (m:find("^[0-9a-f:]+$") ~= nil or m == "router" or m == "unknown" or m == "_port" or m == "_un") and #m <= 17 end
local function num(x) local n = tonumber(x); if not n or n ~= n or n < 0 or n > 1e18 then return "0" end return fmt("%.0f", n) end
local function lst(x) if x and x:find("^[0-9x,]+$") and #x <= 400 then return x end return "" end
local function str(s)
    s = s:gsub("[%z\1-\31\127]", "")
    if #s > 64 then s = s:sub(1, 64):gsub("[\128-\191]*$", ""):gsub("[\192-\255]$", "") end
    s = s:gsub('[\\"<>&/\']', function(c) return fmt("\\u%04x", c:byte()) end)
    return '"' .. s .. '"'
end
local out = {}
local function put(s) out[#out + 1] = s end

-- Names and connection kinds. Sources, best first: the name the owner gave in
-- the admin UI and the firmware's own device lists (both hold the devices that
-- are attached right now), then the host name a device gave when it asked for
-- its address. What was seen is remembered in "names" next to the history, so
-- a device that is away keeps its name and its network.
local name, kind = {}, {}
local function utf8(n)
    if n < 128 then return string.char(n) end
    if n < 2048 then return string.char(192 + math.floor(n / 64), 128 + n % 64) end
    if n < 65536 then return string.char(224 + math.floor(n / 4096), 128 + math.floor(n / 64) % 64, 128 + n % 64) end
    if n < 1114112 then return string.char(240 + math.floor(n / 262144), 128 + math.floor(n / 4096) % 64, 128 + math.floor(n / 64) % 64, 128 + n % 64) end
    return ""
end
local ENT = { amp = "&", lt = "<", gt = ">", quot = '"', apos = "'" }
local function clean(n)
    if not n then return nil end
    n = n:gsub("&#[xX](%x+);", function(h) return utf8(tonumber(h, 16) or 0) end)
    n = n:gsub("&#(%d+);", function(d) return utf8(tonumber(d) or 0) end)
    n = n:gsub("&(%a+);", function(e) return ENT[e] end)
    n = n:gsub("[%z\1-\31\127]", " "):gsub("^%s+", ""):gsub("%s+$", "")
    if n == "" or n == "*" then return nil end
    return n
end
local function okkind(c)
    if not c then return nil end
    c = c:gsub("^%s+", ""):gsub("%s+$", "")
    if c ~= "" and c:find("^[%w%.%+ ]+$") and #c <= 24 then return c end
    return nil
end
local function okmac(m) if m and #m == 17 and m:find("^[0-9A-Fa-f:]+$") then return m:lower() end return nil end
local cached = {}
each(D .. "/names", function(l)
    local m, c, n = l:match("^([0-9a-f:]+)\t([^\t]*)\t(.*)$")
    m = okmac(m)
    if m then cached[m] = c .. "\t" .. n; name[m] = clean(n); kind[m] = okkind(c) end
end)
do  -- lowest: host names from the address hand-out
    local seen = {}
    each(LEASES, function(l)
        local m, n = l:match("^%d+ (%S+) %S+ (%S+)")
        m = okmac(m); n = clean(n)
        if m and n and not name[m] then seen[m] = n end
    end)
    for m, n in pairs(seen) do name[m] = n end
end
do  -- the firmware's list of attached devices: <device> blocks with Name, MAC, ConnectionType
    local f = io.open(NAMES, "r")
    if f then
        local x = f:read("*a") or ""; f:close()
        for blk in x:gmatch("<device>(.-)</device>") do
            local m = okmac(blk:match("<MAC>%s*([0-9A-Fa-f:]+)%s*</MAC>"))
            if m then
                local n = clean(blk:match("<Name>(.-)</Name>")); local c = okkind(blk:match("<ConnectionType>(.-)</ConnectionType>"))
                if n then name[m] = n end
                if c then kind[m] = c end
            end
        end
    end
end
do  -- the same devices as the admin UI keeps them: sections of option lines; a name set by the owner wins
    local m, n, u, c
    local function done()
        m = okmac(m)
        if m then
            local best = clean(u) or clean(n)
            if best then name[m] = best end
            c = okkind(c); if c then kind[m] = c end
        end
        m, n, u, c = nil, nil, nil, nil
    end
    each(DEVS, function(l)
        if l:find("^config ") then done(); return end
        local k, v = l:match("^%s*option (%S+) '(.*)'%s*$")
        if not k then return end
        if k == "mac" then m = v elseif k == "name" then n = v elseif k == "devNameUser" then u = v elseif k == "connection" then c = v end
    end)
    done()
end
do  -- remember; the file is written only when something in it changed
    local keys, changed = {}, false
    for m in pairs(name) do keys[#keys + 1] = m end
    for m in pairs(kind) do if not name[m] then keys[#keys + 1] = m end end
    table.sort(keys)
    local lines = {}
    for _, m in ipairs(keys) do
        local v = (kind[m] or "") .. "\t" .. ((name[m] or ""):gsub("\t", " "))
        if cached[m] ~= v then changed = true end
        lines[#lines + 1] = m .. "\t" .. v
    end
    if changed and #lines > 0 and #lines <= 2000 then
        local f = io.open(D .. "/names.new", "w")
        if f then f:write(table.concat(lines, "\n"), "\n"); f:close(); os.rename(D .. "/names.new", D .. "/names") end
    end
end

local hour = ""
do local f = io.open(R .. "/curhour", "r"); if f then hour = (f:read("*l") or ""):match("^%d+$") or ""; f:close() end end
put(fmt('{"v":1,"t":%s,"tick":%d,"hour":"%s"', num(NOW), TICK, hour))

put(',"dev":{')
local first = true
each(R .. "/devs", function(l)
    local m, a, b, ip = l:match("^(%S+) (%S+) (%S+) (%S+)")
    if not who(m) then return end
    if not ip:find("^[0-9a-f:.]+$") or #ip > 45 then ip = "" end
    put(fmt('%s"%s":[%s,%s,"%s",%s,"%s"]', first and "" or ",", m, num(a), num(b), ip, str(name[m] or ""), kind[m] or ""))
    first = false
end)
put("}")

-- the running hour: counts of outside addresses and of the port notes come from their own files
local hc, rs, is, rl, il = {}, {}, {}, {}, {}
each(R .. "/hosts", function(l) local m = l:match("^(%S+) "); if m then hc[m] = (hc[m] or 0) + 1 end end)
each(R .. "/ports", function(l)
    local m, k, p, c = l:match("^(%S+) (%S+) (%d+) (%d+)")
    if not m then return end
    if k == "R" then rs[m] = (rs[m] or 0) + c; rl[m] = (rl[m] and (rl[m] .. ",") or "") .. p .. "x" .. c
    else is[m] = (is[m] or 0) + c; il[m] = (il[m] and (il[m] .. ",") or "") .. p .. "x" .. c end
end)
put(',"cur":[')
first = true
each(R .. "/cur", function(l)
    local m, wu, wd, lt, lr, nc = l:match("^(%S+) (%S+) (%S+) (%S+) (%S+) (%S+)")
    if not who(m) then return end
    put(fmt('%s["%s",%s,%s,%s,%s,%d,%d,%d,"%s","%s"]', first and "" or ",", m, num(wu), num(wd), num((tonumber(lt) or 0) + (tonumber(lr) or 0)), num(nc), hc[m] or 0, rs[m] or 0, is[m] or 0, lst(rl[m]), lst(il[m])))
    first = false
end)
put("]")

local lastt = 0
do local f = io.open(R .. "/lastt", "r"); if f then lastt = tonumber(f:read("*l") or "") or 0; f:close() end end
put(fmt(',"look":%s,"live":[', num(lastt)))
first = true
local secs = TICK
each(R .. "/live", function(l)
    local t, a, b = l:match("^T (%S+) (%S+) (%S+)")
    if t then secs = tonumber(a) or TICK; return end
    local m, u, d, _, _, c = l:match("^(%S+) (%S+) (%S+) (%S+) (%S+) (%S+)")
    if not who(m) then return end
    put(fmt('%s["%s",%s,%s,%s]', first and "" or ",", m, num(u), num(d), num(c)))
    first = false
end)
put(fmt('],"secs":%d', secs > 0 and secs or TICK))

-- hours of the last two days, days of the last two months
local hcut = os.date("%Y%m%d%H", NOW - 49 * 3600)
put(',"hours":[')
first = true
each(D .. "/hours", function(l)
    local k, m, wu, wd, lt, lr, nc, hs, r, i, r2, i2 = l:match("^(%d+) (%S+) (%S+) (%S+) (%S+) (%S+) (%S+) (%S+) (%S+) (%S+) (%S+) (%S+)")
    if not k or #k ~= 10 or k < hcut or not who(m) then return end
    put(fmt('%s["%s","%s",%s,%s,%s,%s,%s,%s,%s,"%s","%s"]', first and "" or ",", k, m, num(wu), num(wd), num((tonumber(lt) or 0) + (tonumber(lr) or 0)), num(nc), num(hs), num(r), num(i), lst(r2), lst(i2)))
    first = false
end)
put("]")
local dcut = os.date("%Y%m%d", NOW - 63 * 86400)
put(',"days":[')
first = true
each(D .. "/days", function(l)
    local k, m, wu, wd, lt, lr, nc, hs, r, i = l:match("^(%d+) (%S+) (%S+) (%S+) (%S+) (%S+) (%S+) (%S+) (%S+) (%S+)")
    if not k or #k ~= 8 or k < dcut or not who(m) then return end
    put(fmt('%s["%s","%s",%s,%s,%s,%s,%s,%s,%s]', first and "" or ",", k, m, num(wu), num(wd), num((tonumber(lt) or 0) + (tonumber(lr) or 0)), num(nc), num(hs), num(r), num(i)))
    first = false
end)
put("]")
local since = ""
for _, n in ipairs({ "days", "hours" }) do
    local f = io.open(D .. "/" .. n, "r")
    if f then since = ((f:read("*l") or ""):match("^(%d+) ") or ""):sub(1, 8); f:close() end
    if since ~= "" then break end
end
put(fmt(',"since":"%s"}', since))

local line = '<script type="application/json" ' .. MARK .. '>' .. table.concat(out) .. '</script>'
-- the line replaces the one that holds the mark; the file is rewritten in place so the bind mount stays valid
local a = page:find(MARK, 1, true)
local s = a
while s > 1 and page:sub(s - 1, s - 1) ~= "\n" do s = s - 1 end
local e = page:find("\n", a, true) or (#page + 1)
local new = page:sub(1, s - 1) .. line .. page:sub(e)
local wf = io.open(PAGE, "r+")
if not wf then os.exit(0) end
wf:close()
wf = assert(io.open(PAGE, "w"))
wf:write(new); wf:close()
LUA
}
publish() {
    for pg in $PAGE; do
        [ -f "$pg" ] || continue
        [ -f "$RUN/pub.lua" ] || write_pub
        lua "$RUN/pub.lua" "$RUN" "$DATA" "$pg" "$NAMES" "$(now)" "$TICK" "$DEVLIST" "$LEASES" 2>> "$RUN/log" || log "the page data could not be written"
    done
    return 0
}

close_hour() {   # $1 = the hour that is over
    if [ -s "$RUN/cur" ]; then
        awk -v H="$1" '
            M == "hosts" { hc[$1]++; next }
            M == "ports" { if ($2 == "R") { rs[$1] += $4; rl[$1] = rl[$1] (rl[$1] == "" ? "" : ",") $3 "x" $4 }
                           else { is[$1] += $4; il[$1] = il[$1] (il[$1] == "" ? "" : ",") $3 "x" $4 } next }
            { printf "%s %s %.0f %.0f %.0f %.0f %.0f %d %d %d %s %s\n", H, $1, $2, $3, $4, $5, $6, hc[$1], rs[$1], is[$1], (rl[$1] == "" ? "-" : rl[$1]), (il[$1] == "" ? "-" : il[$1]) }
        ' M=hosts "$RUN/hosts" M=ports "$RUN/ports" M=cur "$RUN/cur" >> "$DATA/hours"
    fi
    : > "$RUN/cur"; : > "$RUN/hosts"; : > "$RUN/ports"
    [ -s "$RUN/devs" ] && cp "$RUN/devs" "$DATA/devices.new" && mv "$DATA/devices.new" "$DATA/devices"
    rm -f "$DATA/partial"
}

# whole days that are over -> "days", whole months -> "months"; old records go
rollup() {   # $1 = now
    [ -f "$DATA/hours" ] || return 0
    today=$(dkey "$1"); month=$(date -d "@$1" +%Y%m)
    [ -f "$DATA/days" ] || : > "$DATA/days"
    [ -f "$DATA/months" ] || : > "$DATA/months"
    last=$(tail -n 1 "$DATA/days" | cut -d' ' -f1); case "$last" in ''|*[!0-9]*) last=0 ;; esac
    awk -v LAST="$last" -v TODAY="$today" '
        { d = substr($1, 1, 8); if (d + 0 <= LAST + 0 || d + 0 >= TODAY + 0) next
          k = d " " $2; if (!(k in s)) { s[k] = 1; ord[++n] = k }
          wu[k] += $3; wd[k] += $4; lt[k] += $5; lr[k] += $6; nc[k] += $7; if ($8 + 0 > hm[k]) hm[k] = $8 + 0; rs[k] += $9; is[k] += $10 }
        END { for (i = 1; i <= n; i++) { k = ord[i]; printf "%s %.0f %.0f %.0f %.0f %.0f %d %d %d\n", k, wu[k], wd[k], lt[k], lr[k], nc[k], hm[k], rs[k], is[k] } }
    ' "$DATA/hours" > "$DATA/days.add"
    if [ -s "$DATA/days.add" ]; then
        cat "$DATA/days.add" >> "$DATA/days"
        cut=$(dkey $(($1 - KEEPH * 86400)))
        awk -v C="$cut" 'substr($1, 1, 8) + 0 >= C + 0' "$DATA/hours" > "$DATA/hours.new" && mv "$DATA/hours.new" "$DATA/hours"
    fi
    rm -f "$DATA/days.add"
    last=$(tail -n 1 "$DATA/months" | cut -d' ' -f1); case "$last" in ''|*[!0-9]*) last=0 ;; esac
    awk -v LAST="$last" -v MONTH="$month" '
        { d = substr($1, 1, 6); if (d + 0 <= LAST + 0 || d + 0 >= MONTH + 0) next
          k = d " " $2; if (!(k in s)) { s[k] = 1; ord[++n] = k }
          wu[k] += $3; wd[k] += $4; lt[k] += $5; lr[k] += $6 }
        END { for (i = 1; i <= n; i++) { k = ord[i]; printf "%s %.0f %.0f %.0f %.0f\n", k, wu[k], wd[k], lt[k], lr[k] } }
    ' "$DATA/days" > "$DATA/months.add"
    if [ -s "$DATA/months.add" ]; then
        cat "$DATA/months.add" >> "$DATA/months"
        cut=$(dkey $(($1 - KEEPD * 86400)))
        awk -v C="$cut" '$1 + 0 >= C + 0' "$DATA/days" > "$DATA/days.new" && mv "$DATA/days.new" "$DATA/days"
        cut=$(date -d "@$(($1 - KEEPM * 31 * 86400))" +%Y%m)
        awk -v C="$cut" '$1 + 0 >= C + 0' "$DATA/months" > "$DATA/months.new" && mv "$DATA/months.new" "$DATA/months"
    fi
    rm -f "$DATA/months.add"
}

# A look runs every few seconds, so it starts as few programs as it can: the
# clock, the two table listings and one Lua run. Everything else is done with
# what the shell has built in. (The look was an awk program first; on the
# router that took about ten times the processor time of the Lua one.)
GN=0; CH=""; HT=-1; WAN=""
cycle() {
    T=$(now)
    case "$T" in ''|*[!0-9]*) return 1 ;; esac
    # the hour the look belongs to; "date" is asked only when a 5-minute mark has passed
    if [ "$(( (T - 1) / 300 ))" != "$HT" ]; then H=$(hkey $((T - 1))); HT=$(( (T - 1) / 300 )); fi
    case "$H" in ''|*[!0-9]*) HT=-1; return 1 ;; esac
    if [ "${H%??????}" -lt 2024 ]; then
        # the clock is not set yet (early in a boot): count nothing, start over later
        [ -f "$RUN/noclock" ] || { : > "$RUN/noclock"; log "the clock is not set; waiting"; }
        [ ! -f "$RUN/flows" ] || rm -f "$RUN/flows"
        return 0
    fi
    [ ! -f "$RUN/noclock" ] || rm -f "$RUN/noclock"
    [ -f "$RUN/look.lua" ] || write_look
    [ -n "$CH" ] || { [ -f "$RUN/curhour" ] && read CH < "$RUN/curhour"; }
    for f in cur hosts ports devs; do [ -f "$RUN/$f" ] || : > "$RUN/$f"; done
    if [ -n "$CH" ] && [ "$CH" != "$H" ]; then
        close_hour "$CH"
        rollup "$T"
        log "hour $CH closed"
    fi
    [ "$CH" = "$H" ] || { echo "$H" > "$RUN/curhour"; CH=$H; }
    L=""; [ -f "$RUN/last" ] && read L < "$RUN/last"
    case "$L" in *unknown_src=1*) GN=0 ;; esac
    if [ "$GN" -le 0 ] || [ ! -s "$RUN/self" ]; then
        gather "$T"
        WAN=$(wan_dev)
        GN=$NEIGH_EVERY
    fi
    GN=$((GN - 1))
    WRX=""; WTX=""; PRX=""; PTX=""; pw=""
    if [ -n "$WAN" ] && [ -r "$ROOT/sys/class/net/$WAN/statistics/rx_bytes" ]; then
        read WRX < "$ROOT/sys/class/net/$WAN/statistics/rx_bytes"
        read WTX < "$ROOT/sys/class/net/$WAN/statistics/tx_bytes"
        [ -f "$RUN/wanport" ] && read pw PRX PTX < "$RUN/wanport"
        [ "$pw" = "$WAN" ] || { PRX=""; PTX=""; }
    fi
    { conntrack -L 2>/dev/null; conntrack -L -f ipv6 2>/dev/null; } > "$RUN/snap"
    if [ ! -s "$RUN/snap" ]; then
        [ -f "$RUN/nosnap" ] || { : > "$RUN/nosnap"; log "the connection table could not be read; looks are skipped until it can"; }
        return 1    # the state stays as it is
    fi
    [ ! -f "$RUN/nosnap" ] || rm -f "$RUN/nosnap"
    if [ -f "$RUN/flows" ]; then BASE=0; else BASE=1; fi
    LT=""; [ -f "$RUN/lastt" ] && read LT < "$RUN/lastt"
    case "$LT" in ''|*[!0-9]*) LT=$((T - TICK)) ;; esac
    # the look writes into n/ and puts its files in place itself, as its last step
    if lua "$RUN/look.lua" "$BASE" "$T" "$((T - LT))" "$HCAP" "$WRX" "$WTX" "$PRX" "$PTX" "$RUN" 2>> "$RUN/log"; then
        echo "$T" > "$RUN/lastt"
        [ -n "$WAN" ] && [ -n "$WRX" ] && echo "$WAN $WRX $WTX" > "$RUN/wanport"
        L=""; read L < "$RUN/last"
        case "$L" in
            *new_devices=0) ;;
            *) cp "$RUN/devs" "$DATA/devices.new" && mv "$DATA/devices.new" "$DATA/devices" ;;
        esac
    else
        log "a look failed; the state of the look before it is kept"
    fi
    return 0
}

save_partial() {
    CH=$(cat "$RUN/curhour" 2>/dev/null)
    case "$CH" in ''|*[!0-9]*) return 0 ;; esac
    [ -s "$RUN/cur" ] || return 0
    { echo "H $CH"; cat "$RUN/cur"; } > "$DATA/partial.new" && mv "$DATA/partial.new" "$DATA/partial"
}
# after a reboot the hour that was running comes back from "partial"
restore() {
    if [ ! -s "$RUN/cur" ] && [ -s "$DATA/partial" ]; then
        ph=$(sed -n '1s/^H \([0-9][0-9]*\)$/\1/p' "$DATA/partial")
        if [ -n "$ph" ]; then
            sed '1d' "$DATA/partial" | grep -E '^[A-Za-z0-9_:]+( [0-9]+){5}$' > "$RUN/cur"
            echo "$ph" > "$RUN/curhour"; : > "$RUN/hosts"; : > "$RUN/ports"
        fi
    fi
    rm -f "$DATA/partial"
    [ ! -s "$RUN/devs" ] && [ -s "$DATA/devices" ] && cp "$DATA/devices" "$RUN/devs"
    return 0
}

keep() {
    trap '' HUP
    SLP=""
    trap '[ -z "$SLP" ] || kill "$SLP" 2>/dev/null; save_partial; log "collector ended"; exit 0' TERM INT
    log "collector started (a look every $TICK s, history in $DATA)"
    k=0
    while :; do
        cycle
        k=$((k + 1))
        [ "$LOOPS" != 0 ] && [ "$k" -ge "$LOOPS" ] && break
        [ "$((k % SAVE_EVERY))" != 0 ] || save_partial
        [ "$((k % PUB_EVERY))" != 1 ] && [ "$PUB_EVERY" != 1 ] || publish
        case "$T" in ''|*[!0-9]*) T=0 ;; esac
        sleep $((TICK - T % TICK)) &
        SLP=$!
        wait "$SLP"
        SLP=""
    done
    save_partial
}

# ---------------------------------------------------------------- output
hb='function hb(x) { if (x >= 1073741824) return sprintf("%.2f GB", x / 1073741824); if (x >= 1048576) return sprintf("%.1f MB", x / 1048576); if (x >= 1024) return sprintf("%.0f KB", x / 1024); return sprintf("%.0f B", x) }'

show() {
    if p=$(running_pid); then
        echo "   collector:            running (a look every $TICK s)"
        # processor time of the collector and of everything it has run
        up=$(cut -d' ' -f1 /proc/uptime 2>/dev/null)
        sed 's/^.*) //' "/proc/$p/stat" 2>/dev/null | awk -v UP="$up" '{ c = ($12 + $13 + $14 + $15) / 100; r = UP - $20 / 100; if (r > 0) printf "   processor time used:  %.1f s in %d s of running (%.2f %% of one core)\n", c, r, 100 * c / r }'
    else
        echo "   collector:            not running"
    fi
    case "$DATA" in "$RUN"/*) echo "   history is kept in:   RAM ($DATA) - a reboot removes it" ;; *) echo "   history is kept in:   $DATA (flash)" ;; esac
    if [ -f "$ETC/orbi-traffic.sh" ] && { [ -L "$RCLINK" ] || [ -e "$RCLINK" ]; }; then
        echo "   started at every boot: yes (installed in $ETC)"
    else
        echo "   started at every boot: no"
    fi
    [ -s "$RUN/last" ] && echo "   last look:            $(date -d "@$(cat "$RUN/lastt" 2>/dev/null || echo 0)" '+%H:%M:%S' 2>/dev/null), $(cat "$RUN/last")"
    [ -s "$RUN/devs" ] && echo "   devices seen so far:  $(grep -c . "$RUN/devs")"
    if [ -s "$RUN/cur" ]; then
        awk "$hb"'
            { if ($1 == "_port") { pu = $2; pd = $3 } else if ($1 == "_un") un = $2; else { wu += $2; wd += $3 } }
            END {
                printf "   this hour so far:     internet down %s, up %s\n", hb(wd), hb(wu)
                if (pd + pu > 0) printf "   the internet port itself counted: down %s, up %s -> %.1f %% of it is accounted to devices\n", hb(pd), hb(pu), 100 * (wd + wu) / (pd + pu)
                if (un > 0) printf "   not attributable:     %s\n", hb(un)
            }' "$RUN/cur"
    fi
    for f in hours days months; do
        [ -s "$DATA/$f" ] && echo "   $f on record:      $(cut -d' ' -f1 "$DATA/$f" | sort -u | grep -c .) ($(head -n 1 "$DATA/$f" | cut -d' ' -f1) to $(tail -n 1 "$DATA/$f" | cut -d' ' -f1))"
    done
    return 0
}

report() {   # $1 = today | hour, $2 = 1 for whole addresses
    T=$(now); today=$(dkey "$T")
    for f in cur hosts ports live devs; do [ -f "$RUN/$f" ] || { echo "   nothing counted yet (the collector has not run)"; return 0; }; done
    HF=/dev/null; [ "$1" = today ] && [ -f "$DATA/hours" ] && HF=$DATA/hours
    awk -v DAY="$today" -v FULL="$2" -v WHAT="$1" "$hb"'
        M == "hours" { if (substr($1, 1, 8) != DAY) next; m = $2; wu[m] += $3; wd[m] += $4; lo[m] += $5 + $6; nc[m] += $7; if ($8 + 0 > hm[m]) hm[m] = $8 + 0; rs[m] += $9; is[m] += $10; all[m] = 1; next }
        M == "cur" { m = $1; wu[m] += $2; wd[m] += $3; lo[m] += $4 + $5; nc[m] += $6; all[m] = 1; next }
        M == "hosts" { ch[$1]++; next }
        M == "ports" { if ($2 == "R") rs[$1] += $4; else is[$1] += $4; next }
        M == "live" { if ($1 == "T") { secs = $3; next } ru[$1] = $2; rd[$1] = $3; cn[$1] = $6; next }
        M == "devs" { ip[$1] = $4; next }
        END {
            for (m in ch) if (ch[m] > hm[m]) hm[m] = ch[m]
            n = 0
            for (m in all) if (substr(m, 1, 1) != "_") { o[++n] = m; td += wd[m]; tu += wu[m] }
            for (i = 1; i <= n; i++) for (j = i + 1; j <= n; j++) if (wu[o[j]] + wd[o[j]] > wu[o[i]] + wd[o[i]]) { t = o[i]; o[i] = o[j]; o[j] = t }
            if (secs < 1) secs = 5
            printf "   %s, internet traffic per device (largest first)\n", (WHAT == "hour" ? "the hour now running" : "today so far")
            printf "   %-26s %10s %10s %10s %9s %9s %5s %6s %6s %5s %5s\n", "device", "down", "up", "local", "now down", "now up", "conn", "opened", "hosts", "risky", "inbnd"
            for (i = 1; i <= n; i++) {
                m = o[i]
                if (index(m, ":")) lab = (FULL == 1) ? m " " ip[m] : "device .." substr(m, length(m) - 4)
                else lab = (m == "router") ? "(the router itself)" : "(no device known)"
                printf "   %-26s %10s %10s %10s %7.1f M %7.1f M %5d %6d %6d %5d %5d\n", lab, hb(wd[m]), hb(wu[m]), hb(lo[m]), rd[m] * 8 / secs / 1000000, ru[m] * 8 / secs / 1000000, cn[m], nc[m], hm[m], rs[m], is[m]
            }
            printf "   %-26s %10s %10s\n", "all devices", hb(td), hb(tu)
            if (wd["_port"] + wu["_port"] > 0) printf "   %-26s %10s %10s   (%.1f %% accounted to devices)\n", "the internet port itself", hb(wd["_port"]), hb(wu["_port"]), 100 * (td + tu) / (wd["_port"] + wu["_port"])
            if (wu["_un"] > 0) printf "   %-26s %10s\n", "not attributable", hb(wu["_un"])
            print "   local: sent and received inside the home. now down/up: Mbit/s over the last look. conn: internet connections open now."
            print "   opened: internet connections opened in the period. hosts: different outside addresses in one hour, at most."
            print "   risky: connections to ports that malware likes. inbnd: connections that came in from outside."
        }' M=hours "$HF" M=cur "$RUN/cur" M=hosts "$RUN/hosts" M=ports "$RUN/ports" M=live "$RUN/live" M=devs "$RUN/devs"
}

case "${1:-status}" in
    keep)
        rundir
        keep
        ;;
    cycle)
        # one look, for the local test
        rundir
        cycle
        ;;
    publish)
        # write the page's data line now (the collector does it by itself about once a minute)
        rundir
        write_pub
        publish
        ;;
    start)
        echo "==== orbi-traffic v1: start ===="
        for t in conntrack ip awk lua; do
            command -v "$t" >/dev/null 2>&1 || { echo "PROBLEM: no $t on this firmware. Nothing was changed."; exit 1; }
        done
        if [ "$(cat "$ROOT/proc/sys/net/netfilter/nf_conntrack_acct" 2>/dev/null)" != 1 ]; then
            echo "PROBLEM: the connection table does not count bytes here (nf_conntrack_acct is not 1). Nothing was changed."
            exit 1
        fi
        rundir || { echo "PROBLEM: cannot create $RUN. Nothing was changed."; exit 1; }
        if p=$(running_pid); then
            kill "$p" 2>/dev/null
            i=0; while kill -0 "$p" 2>/dev/null && [ "$i" -lt 10 ]; do sleep 1; i=$((i + 1)); done
        fi
        # connections are measured from now on: what they carried before is not counted
        rm -f "$RUN/pid" "$RUN/flows" "$RUN/lastt" "$RUN/wanport" "$RUN/live" "$RUN/last" "$RUN/noclock" "$RUN/nosnap"
        restore
        write_look
        write_pub
        sh "$SELF" keep </dev/null >/dev/null 2>&1 &
        echo $! > "$RUN/pid"
        sleep 2
        show
        if running_pid >/dev/null; then
            echo "RESULT: the collector runs. It adds no firewall rule and changes no setting; it reads the connection table every $TICK s. See the numbers: sh $SELF report    End it: sh $SELF stop"
        else
            echo "PROBLEM: the collector did not stay up; see $RUN/log"
        fi
        echo "==== DONE at $(date '+%H:%M:%S') ===="
        ;;
    stop)
        echo "==== orbi-traffic v1: stop ===="
        if p=$(running_pid); then
            kill "$p" 2>/dev/null
            i=0; while kill -0 "$p" 2>/dev/null && [ "$i" -lt 10 ]; do sleep 1; i=$((i + 1)); done
            kill -0 "$p" 2>/dev/null && kill -9 "$p" 2>/dev/null
            echo "   collector ended"
        else
            echo "   collector was not running"
        fi
        [ -d "$RUN" ] && rm -f "$RUN/pid" "$RUN/flows"
        if running_pid >/dev/null; then
            echo "PROBLEM: the collector is still running; see: ps w | grep orbi-traffic"
        else
            echo "RESULT: the collector does not run any more. What it counted is still in $DATA."
        fi
        echo "==== DONE at $(date '+%H:%M:%S') ===="
        ;;
    boot)
        # run by the boot script: no output, never waits in the foreground
        for t in conntrack ip awk lua; do
            command -v "$t" >/dev/null 2>&1 || exit 1
        done
        rundir || exit 1
        # the byte counting of the connection table may be switched on late in the boot
        i=0
        while [ "$(cat "$ROOT/proc/sys/net/netfilter/nf_conntrack_acct" 2>/dev/null)" != 1 ]; do
            i=$((i + 1)); [ "$i" -le 60 ] || { log "boot: the connection table does not count bytes; not started"; exit 1; }
            sleep 5
        done
        if p=$(running_pid); then kill "$p" 2>/dev/null; sleep 1; fi
        rm -f "$RUN/pid" "$RUN/flows" "$RUN/lastt" "$RUN/wanport" "$RUN/live" "$RUN/last" "$RUN/noclock" "$RUN/nosnap"
        restore
        write_look
        write_pub
        log "boot"
        sh "$SELF" keep </dev/null >/dev/null 2>&1 &
        echo $! > "$RUN/pid"
        ;;
    install)
        echo "==== orbi-traffic v1: install ===="
        for t in conntrack ip awk lua; do
            command -v "$t" >/dev/null 2>&1 || { echo "PROBLEM: no $t on this firmware. Nothing was changed."; exit 1; }
        done
        mkdir -p "$ETC/data" 2>/dev/null && chmod 700 "$ETC/data" || { echo "PROBLEM: cannot create $ETC. Nothing was changed."; exit 1; }
        if [ "$HERE" != "$ETC" ]; then
            cp "$SELF" "$ETC/orbi-traffic.sh" || { echo "PROBLEM: copy to $ETC failed. Nothing else was changed."; exit 1; }
            # what was counted so far goes along, unless the installed copy has a history already
            if [ ! -s "$ETC/data/hours" ] && [ ! -s "$ETC/data/days" ] && [ ! -s "$ETC/data/partial" ]; then
                for f in hours days months devices partial; do
                    [ ! -s "$DATA/$f" ] || cp "$DATA/$f" "$ETC/data/$f"
                done
                echo "   history counted so far copied to $ETC/data"
            else
                echo "   $ETC/data has a history already: left as it is"
            fi
        fi
        chmod 755 "$ETC/orbi-traffic.sh"
        cat > "$INIT" <<'EOT'
#!/bin/sh /etc/rc.common
# orbi-traffic: counts how much each home device sends and receives, see
# /etc/orbi-traffic/orbi-traffic.sh. Reads the connection table; adds no
# firewall rule and changes no setting.
# Remove with: sh /etc/orbi-traffic/orbi-traffic.sh uninstall
START=99
STOP=10

boot() {
    start
}

start() {
    [ -f /etc/orbi-traffic/orbi-traffic.sh ] || return 0
    sh /etc/orbi-traffic/orbi-traffic.sh boot >/dev/null 2>&1 </dev/null &
}

stop() {
    [ -f /etc/orbi-traffic/orbi-traffic.sh ] || return 0
    sh /etc/orbi-traffic/orbi-traffic.sh stop >/dev/null 2>&1
}
EOT
        chmod 755 "$INIT"
        ln -sf ../init.d/orbi-traffic "$RCLINK"
        if [ ! -s "$INIT" ] || [ ! -L "$RCLINK" ]; then
            echo "PROBLEM: the boot script or its link could not be written; see: ls -l $INIT $RCLINK"
            exit 1
        fi
        ls -l "$ETC" "$INIT" "$RCLINK" 2>&1 | sed 's/^/   /'
        echo "RESULT: installed. From the next boot on the collector starts by itself and keeps its history in $ETC/data (flash; written once an hour and every 10 minutes for the running hour). Nothing was started or stopped now. Use the installed copy from here on: sh $ETC/orbi-traffic.sh start    Remove: sh $ETC/orbi-traffic.sh uninstall"
        echo "==== DONE at $(date '+%H:%M:%S') ===="
        ;;
    uninstall)
        echo "==== orbi-traffic v1: uninstall ===="
        rm -f "$RCLINK" "$INIT" "$ETC/orbi-traffic.sh"
        if [ -e "$INIT" ] || [ -L "$RCLINK" ] || [ -e "$RCLINK" ] || [ -e "$ETC/orbi-traffic.sh" ]; then
            echo "PROBLEM: something could not be removed; see: ls -l $ETC $INIT $RCLINK"
        else
            echo "RESULT: no longer started at boot. A collector that runs now goes on until a reboot or \"stop\" (run \"stop\" before \"uninstall\"). The history in $ETC/data was left; remove it by hand if it is not wanted."
        fi
        echo "==== DONE at $(date '+%H:%M:%S') ===="
        ;;
    report)
        echo "==== orbi-traffic v1 report ===="
        case "${2:-}" in
            hour) report hour 0 ;;
            full) report today 1 ;;
            *) report today 0 ;;
        esac
        echo "==== DONE ===="
        ;;
    status)
        echo "==== orbi-traffic v1 status ===="
        show
        echo "-- last lines of the log"
        tail -n 8 "$RUN/log" 2>/dev/null | sed 's/^/   /'
        echo "==== DONE ===="
        ;;
    *)
        echo "usage: sh $0 status|start|stop|report [hour|full]|install|uninstall"
        ;;
esac
