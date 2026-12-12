#!/bin/sh
# Meteo Alarm Kindle: always-on time & weather dashboard for a jailbroken Kindle, started
# from KUAL. Grew out of rekindle (an earlier dashboard script).
# Target: Kindle Paperwhite 1, FW 5.6.x, BusyBox 1.17 ash, FBInk in /usr/bin.
#
# Usage: meteoalarmkindle.sh start [simple|weather] [portrait|landscape] | stop | status | run [...] | fetch
#   start   launch the dashboard in the background (used by KUAL); the view is the current
#           weather with an hourly precipitation chart when some is due, else the next three
#           days (simple, default), or with the next five days (weather)
#   stop    stop it and bring the normal Kindle UI back
#   status  print whether it is running (and its layout) and the last weather data
#   run     run the dashboard loop in the foreground
#   fetch   fetch weather once and print the parsed values
#   preview draw one screen from the saved data and exit (testing)
#
# While running, pressing the power button exits back to the Kindle UI.

export PATH=/usr/sbin:/usr/bin:/sbin:/bin:/mnt/us/libkh/bin
VERSION=2.070

DIR=$(cd "$(dirname "$0")/.." && pwd)
. "$DIR/meteoalarmkindle.conf"
LANDSCAPE_ROTA=${LANDSCAPE_ROTA:-2}
LIGHT_1=${LIGHT_1:-4}
LIGHT_2=${LIGHT_2:-10}
LIGHT_3=${LIGHT_3:-24}
export TZ="$TZ_POSIX"

STATE=/tmp/meteoalarmkindle
PIDFILE=$STATE/pid
WEATHER_ENV=$STATE/weather.env
PRESS_LOG=$STATE/pressure.log
LAYOUT_FILE=$STATE/layout
LOG=$DIR/meteoalarmkindle.log

# Liberation Sans, shipped in fonts/ with a glyph width table each (*.wid, made by
# tools/make_widths.py), so text is measured without asking FBInk.
F_BOLD=$DIR/fonts/LiberationSans-Bold.ttf
# One size on every screen: "RESIMȚIT", max / min and wind (regular, capitals, smaller than
# the weather description); the city (bold).
TXT_INFO=30 TXT_CITY=36
F_REG=$DIR/fonts/LiberationSans-Regular.ttf
F_MED=$F_BOLD

log() {
	echo "$(date '+%Y-%m-%d %H:%M:%S') $*" >>"$LOG"
}

# The log keeps the last LOG_DAYS days (5: today and the 4 before). Once a day (at start and
# after midnight) the older days are cut off; their error lines go to meteoalarmkindle-erori.log
# first. An error there is dropped once it is solved: when the main log's last line of the same
# kind (weather, warnings, air, clock) is a success. Lines without a date (messages of the
# tools themselves) belong to the day of the line before. Over 2 MB the log is cut anyway.
ERR_LOG=$DIR/meteoalarmkindle-erori.log
trim_log() {
	[ -f "$LOG" ] || return 0
	tl_cut=$(date -d "@$(($(date +%s) - (${LOG_DAYS:-5} - 1) * 86400))" '+%Y-%m-%d' 2>/dev/null)
	[ -n "$tl_cut" ] || return 0
	awk -v cut="$tl_cut" -v outf="$LOG.tmp" -v err="$ERR_LOG" '
		# The kind of a line: weather (both sources, network, Wi-Fi), warn, air, ntp; or "".
		function kind(l) {
			if (l ~ /^....-..-.. ..:..:.. (weather|met|net|wifi):/) return "weather"
			if (l ~ /^....-..-.. ..:..:.. warn:/) return "warn"
			if (l ~ /^....-..-.. ..:..:.. air:/) return "air"
			if (l ~ /^....-..-.. ..:..:.. ntp:/) return "ntp"
			return ""
		}
		function bad(l) { return l ~ /failed|unexpected|not connected|no network|retry|both sources|error/ }
		# Lines that show the kind works again (others, as "manual refresh", say nothing).
		function good(l) { return l ~ / (weather: model=|met: via|net: back|warn: via|air: AIR|ntp: synced)/ }
		BEGIN {
			# Errors saved earlier.
			while ((getline l < err) > 0) old[++no] = l
			close(err)
		}
		{
			if ($0 ~ /^[0-9][0-9][0-9][0-9]-[0-9][0-9]-[0-9][0-9] /) day = substr($0, 1, 10)
			k = kind($0)
			if (day != "" && day < cut) {
				if (k != "" && bad($0)) new[++nn] = $0
				next
			}
			print > outf
			# The newest line of each kind decides whether its errors are solved.
			if (k != "" && bad($0)) last[k] = "bad"
			else if (k != "" && good($0)) last[k] = "ok"
		}
		END {
			printf "" > outf
			close(outf)
			printf "" > err
			for (i = 1; i <= no; i++) if (last[kind(old[i])] != "ok") print old[i] > err
			for (i = 1; i <= nn; i++) if (last[kind(new[i])] != "ok") print new[i] > err
			close(err)
		}' "$LOG" 2>/dev/null && mv "$LOG.tmp" "$LOG"
	[ -s "$ERR_LOG" ] || rm -f "$ERR_LOG"
	if [ "$(wc -c <"$LOG")" -gt 2000000 ]; then
		tail -n 5000 "$LOG" >"$LOG.tmp" && mv "$LOG.tmp" "$LOG"
	fi
}

# UI language (ro or en), kept in lang.sel. load_lang loads the texts of the language.
LANG_SEL=$DIR/lang.sel

load_lang() {
	l=${REKINDLE_LANG:-$(cat "$LANG_SEL" 2>/dev/null)}
	if [ "$l" = en ]; then
		UI_LANG=en
		T_UNTIL=until T_NOW=now T_RAIN=Rain T_RAINFROM="Rain from" T_MAX=max
		T_SNOW=Snow T_SNOWFROM="Snow from" T_RAINW=Raining T_SNOWW=Snowing
		T_UPDATED=updated T_NODATA="no data since" T_LOADING="Loading weather…"
		T_UPDATING="updating…" T_RETURN="Returning to Kindle…" T_WIFI="restarting Wi-Fi…"
		T_LIGHTT=LIGHT T_LIGHTOFF="LIGHT OFF" T_LIGHTH1="Swipe up or down" T_LIGHTH2="on the left edge of the screen." T_PICK="Choose county" T_PICKTOWN="choose town"
		T_BACK=Back T_PAGE=Page T_CLOSE=Close T_NEXT=Next
		T_FEELS="Feels like" T_WIND=Wind T_HI=High T_LO=Low T_CHARGING=Charging T_CHARGEME="Charge me" T_PROTECT="Battery protection ON"
		T_WARN="YELLOW ORANGE RED" T_WARNCODE=WARNING T_WARNSRC="Source: MeteoAlarm, ANM" T_NOWARN="NO WEATHER WARNINGS"
		T_DAY1=TOMORROW T_DAY2="DAY AFTER" T_NEXT12="NEXT 12 HOURS" T_NOWMARK=now T_RAINUP=RAIN T_SNOWUP=SNOW T_TOTAL=total
		T_LEGSNOW=snow T_LEGRAIN=rain T_LEGDRY="no precipitation" T_POP=rain
		T_SUN=SUN T_UV="UV INDEX" T_POLLEN=POLLEN T_SUNRISE=Sunrise T_SUNSET=Sunset
		T_UVLV="Low|Moderate|High|Very high|Extreme" T_POLLV="Low|Moderate|High|Very high"
		T_NOPOLLEN="no pollen" T_NODATA2="no data"
		T_HUM=HUMIDITY T_HUMLV="Very dry|Dry|Comfortable|Humid|Very humid"
		T_MOON=MOON T_PRESS=PRESSURE T_PRESSTR="fair weather|steady|bad weather" T_AQI=AQI
		T_AQILV="Good|Fair|Moderate|Poor|Very poor|Extremely poor"
		T_M_FLIP="Rotate screen 180°" T_M_VIEW="View:" T_V_SIMPLE=simple T_V_LIST="5-day list"
		T_M_ORIENT="Orientation:" T_O_P=portrait T_O_L=landscape T_M_REFRESH="Refresh weather"
		T_AZI="TODAY AT A GLANCE" T_GOOD="Good hours outside (approx.)" T_NIGHT=Tonight T_FROST=Frost
		T_GUSTS=Gusts T_WARMN="Tropical night" T_NLOW=Low T_AT=at T_NOGOOD="not today" T_TMR=tomorrow
		T_NOGOODT="not tomorrow" T_NORAIN="none in the next %s h" T_DAY2S="DAY AFT."
		T_GOODS="Good hours outside" T_HUMS="hum." T_PROTECTS="Protection ON"
		T_M_TEMP="Temperature:" T_M_CLOCK="Clock:" T_M_LANG="Language: Romanian" T_M_PROT_OFF="Protection ${CHARGE_LIMIT:-80}%: turn off" T_M_PROT_ON="Protection ${CHARGE_LIMIT:-80}%: turn on"
	else
		UI_LANG=ro
		T_UNTIL="până la" T_NOW=acum T_RAIN=Ploaie T_RAINFROM="Ploaie de la" T_MAX=maxim
		T_SNOW=Ninsoare T_SNOWFROM="Ninsoare de la" T_RAINW=Plouă T_SNOWW=Ninge
		T_UPDATED=actualizat T_NODATA="fără date din" T_LOADING="Se descarcă vremea…"
		T_UPDATING="se actualizează…" T_RETURN="Revenire la Kindle…" T_WIFI="repornesc Wi-Fi…"
		T_LIGHTT=LUMINA T_LIGHTOFF="LUMINA STINSĂ" T_LIGHTH1="Glisează în sus sau în jos" T_LIGHTH2="pe marginea stângă a ecranului." T_PICK="Alege județul" T_PICKTOWN="alege localitatea"
		T_BACK=Înapoi T_PAGE=Pagina T_CLOSE=Închide T_NEXT=Înainte
		T_FEELS=Resimțit T_WIND=Vânt T_HI=Max T_LO=Min T_CHARGING="Se încarcă" T_CHARGEME="Încarcă bateria" T_PROTECT="Protecție baterie ON"
		T_WARN="GALBEN PORTOCALIU ROȘU" T_WARNCODE=COD T_WARNSRC="Sursa: MeteoAlarm, ANM" T_NOWARN="FĂRĂ AVERTIZĂRI METEO"
		T_DAY1=MÂINE T_DAY2=POIMÂINE T_NEXT12="URMĂTOARELE 12 ORE" T_NOWMARK=acum T_RAINUP=PLOI T_SNOWUP=ZĂPADĂ T_TOTAL=total
		T_LEGSNOW=ninsoare T_LEGRAIN=ploaie T_LEGDRY="fără precipitații" T_POP=ploaie
		T_SUN=SOARE T_UV="INDICE UV" T_POLLEN=POLEN T_SUNRISE=Răsărit T_SUNSET=Apus
		T_UVLV="Scăzut|Moderat|Ridicat|Foarte ridicat|Extrem" T_POLLV="Scăzut|Moderat|Ridicat|Foarte ridicat"
		T_NOPOLLEN="fără polen" T_NODATA2="fără date"
		T_HUM=UMIDITATE T_HUMLV="Foarte uscat|Uscat|Confortabil|Umed|Foarte umed"
		T_MOON=LUNA T_PRESS=PRESIUNE T_PRESSTR="vreme bună|stabilă|vreme rea" T_AQI=ICA
		T_AQILV="Bun|Acceptabil|Moderat|Slab|Foarte slab|Extrem de slab"
		T_M_FLIP="Întoarce ecranul 180°" T_M_VIEW="Vedere:" T_V_SIMPLE=simplă T_V_LIST="listă 5 zile"
		T_M_ORIENT="Orientare:" T_O_P=portret T_O_L=peisaj T_M_REFRESH="Actualizează vremea"
		T_AZI="AZI PE SCURT" T_GOOD="Ore bune afară (orientativ)" T_NIGHT=Noaptea T_FROST=Îngheț
		T_GUSTS=Rafale T_WARMN="Noapte tropicală" T_NLOW=Minima T_AT=la T_NOGOOD="nu azi" T_TMR=mâine
		T_NOGOODT="nu mâine" T_NORAIN="nu în următoarele %s ore" T_DAY2S="POIM."
		T_GOODS="Ore bune afară" T_HUMS="umid." T_PROTECTS="Protecție ON"
		T_M_TEMP="Temperatura:" T_M_CLOCK="Ora:" T_M_LANG="Limba: engleză" T_M_PROT_OFF="Protecție ${CHARGE_LIMIT:-80}%: oprește" T_M_PROT_ON="Protecție ${CHARGE_LIMIT:-80}%: pornește"
	fi
	# Units: temperature (C or F) and clock (24 h or 12 h with AM/PM).
	UNIT_T=$(cat "$DIR/temp.sel" 2>/dev/null)
	[ "$UNIT_T" = F ] || UNIT_T=C
	CLK12=0
	[ "$(cat "$DIR/clock.sel" 2>/dev/null)" = 12 ] && CLK12=1
}

# Temperature in the chosen unit, rounded.
tconv() {
	if [ "$UNIT_T" = F ]; then
		awk -v v="$1" 'BEGIN { x = sprintf("%.0f", v * 9 / 5 + 32); if (x == "-0") x = "0"; print x }'
	else
		round "$1"
	fi
}
load_lang

# Night hours (NIGHT_START to NIGHT_END, e.g. 23 to 6): weather fetched less often, light off.
is_night() {
	nh=$(date +%H)
	nh=${nh#0}
	ns=${NIGHT_START:-23} ne=${NIGHT_END:-6}
	if [ "$ns" -gt "$ne" ]; then
		[ "$nh" -ge "$ns" ] || [ "$nh" -lt "$ne" ]
	else
		[ "$nh" -ge "$ns" ] && [ "$nh" -lt "$ne" ]
	fi
}

# Minutes between weather fetches now: NIGHT_WEATHER_MINUTES at night, else WEATHER_MINUTES.
weather_minutes() {
	if is_night; then echo "${NIGHT_WEATHER_MINUTES:-60}"; else echo "$WEATHER_MINUTES"; fi
}

is_running() {
	[ -f "$PIDFILE" ] && kill -0 "$(cat "$PIDFILE")" 2>/dev/null
}

# --- Weather ---------------------------------------------------------------

# Extract the body of a top-level JSON object, e.g. "current":{...}.
# Open-Meteo responses are a single line and these objects contain no nested braces.
json_obj() {
	sed -n "s/.*\"$2\":{\([^}]*\)}.*/\1/p" "$1"
}

# Scalar number from an object body.
json_num() {
	echo "$1" | sed -n "s/.*\"$2\":\(-\{0,1\}[0-9.]*\).*/\1/p"
}

# Array body (comma separated) from an object body.
json_arr() {
	echo "$1" | sed -n "s/.*\"$2\":\[\([^]]*\)\].*/\1/p"
}

# Pressure (hPa) and its trend: each reading goes into $PRESS_LOG; the one from about three
# hours ago (2.5 to 4 h) tells rising (+1 hPa or more), falling (-1) or steady. Sets ptr and
# rounds press.
press_trend() {
	ptr="" ptd=""
	[ -n "$press" ] || return 0
	pnow=$(date +%s)
	ptr=$(awk -v now="$pnow" -v p="$press" '
		$1 >= now - 14400 && $1 <= now - 9000 && old == "" { old = $2 }
		END { if (old != "") { d = p - old; print (d >= 1) ? 1 : (d <= -1) ? 3 : 2 } }' "$PRESS_LOG" 2>/dev/null)
	{ awk -v now="$pnow" '$1 >= now - 14400' "$PRESS_LOG" 2>/dev/null; echo "$pnow $press"; } >"$PRESS_LOG.tmp" &&
		mv "$PRESS_LOG.tmp" "$PRESS_LOG"
	press=$(round "$press")
}

# The next five days (comma separated daily arrays, today first and skipped): weekday names
# and day of the month (computed here; BusyBox date cannot parse dates), weather codes, rounded
# high/low and the day's highest precipitation probability, as W_D_* lines.
# wx_days TIMES CODES MAXS MINS POPS
wx_days() {
	awk -v times="$1" -v codes="$2" -v maxs="$3" -v mins="$4" -v pops="$5" -v gusts="$6" '
		function r(v,  x) { x = sprintf("%.0f", v); return (x == "-0") ? "0" : x }
		BEGIN {
			split("0 3 2 5 0 3 5 1 4 6 2 4", off, " ")
			split("Dum Lun Mar Mie Joi Vin Sâm", name, " ")
			n = split(times, t, ","); split(codes, c, ","); split(maxs, hi, ",")
			split(mins, lo, ","); split(pops, p, ","); ng = split(gusts, g, ",")
			ds = ""; dd = ""; cs = ""; his = ""; los = ""; ps = ""; gs = ""
			for (i = 2; i <= n; i++) {
				if (hi[i] == "null" || lo[i] == "null") continue
				gsub(/"/, "", t[i])
				y = substr(t[i], 1, 4) + 0; m = substr(t[i], 6, 2) + 0; d = substr(t[i], 9, 2) + 0
				dm = d
				if (m < 3) y--
				w = (y + int(y / 4) - int(y / 100) + int(y / 400) + off[m] + d) % 7
				# BusyBox awk reads `sep (...)` as a call to a function sep: no
				# parenthesised term directly after a variable in a concatenation.
				sep = (ds == "") ? "" : " "
				cv = (c[i] == "null") ? "-1" : c[i]
				pv = (p[i] == "null") ? 0 : sprintf("%d", p[i])
				hv = r(hi[i]); lv = r(lo[i])
				ds = ds sep name[w + 1]
				dd = dd sep dm
				cs = cs sep cv; his = his sep hv; los = los sep lv; ps = ps sep pv
				# Highest gust of the day, km/h ("-" when unknown, as from MET Norway).
				gv = (i <= ng && g[i] != "null" && g[i] != "") ? sprintf("%.0f", g[i]) : "-"
				gs = gs sep gv
			}
			printf "W_D_DAYS=\"%s\"\nW_D_DATES=\"%s\"\nW_D_CODES=\"%s\"\n", ds, dd, cs
			printf "W_D_MAX=\"%s\"\nW_D_MIN=\"%s\"\nW_D_POP=\"%s\"\nW_D_GUST=\"%s\"\n", his, los, ps, gs
		}'
}

# Hourly array cut to the precipitation window: harr KEY (the forecast has 36 hours).
harr() {
	json_arr "$hourly" "$1" | cut -d, -f1-"${RAIN_LOOKAHEAD_HOURS:-12}"
}

# "Today at a glance" for the portrait (v2.069), from the hourly forecast (36 h, the first
# entry is this hour). Good hours outside (approximate): the longest run of hours in the
# current daylight period (or the next one, if it is night now) that are dry (probability
# under GOOD_POP %, under 0.1 mm, no precipitation code) and calm (gusts under GOOD_GUST
# km/h). Tonight: the current night (or the next one): the lowest temperature and its hour,
# and the highest gust.
# wx_glance TIMES TEMPS GUSTS IS_DAY PROBS AMTS CODES -> W_GOOD ("12:00–15:00", "none" or
# empty), W_GOOD_TMR (1: that daylight period is tomorrow), W_NIGHT ("TMIN HH:00 GUST" or empty)
wx_glance() {
	awk -v times="$1" -v temps="$2" -v gusts="$3" -v isd="$4" -v probs="$5" -v amts="$6" -v codes="$7" \
		-v gpop="${GOOD_POP:-30}" -v ggust="${GOOD_GUST:-40}" '
		function hh(i, add,  h) { h = (substr(T[i], 12, 2) + add) % 24; return sprintf("%02d:00", h) }
		BEGIN {
			n = split(times, T, ","); split(temps, TP, ","); ng = split(gusts, G, ",")
			split(isd, D, ","); split(probs, P, ","); split(amts, A, ","); split(codes, C, ",")
			for (i = 1; i <= n; i++) gsub(/"/, "", T[i])
			good = ""; tmr = 0; night = ""
			s = 0
			for (i = 1; i <= n; i++) if (D[i] == 1) { s = i; break }
			if (s > 0) {
				e = s
				while (e < n && D[e + 1] == 1) e++
				bl = 0; bs = 0; cl = 0; cs = 0
				for (i = s; i <= e; i++) {
					ok = (P[i] != "null" && P[i] + 0 < gpop && A[i] + 0 < 0.1 && C[i] + 0 < 50)
					if (ok && i <= ng && G[i] != "null" && G[i] + 0 >= ggust) ok = 0
					if (ok) { if (cl == 0) cs = i; cl++; if (cl > bl) { bl = cl; bs = cs } }
					else cl = 0
				}
				if (substr(T[s], 1, 10) != substr(T[1], 1, 10)) tmr = 1
				if (bl > 0) good = hh(bs, 0) "–" hh(bs + bl - 1, 1)
				else good = "none"
			}
			s = 0
			for (i = 1; i <= n; i++) if (D[i] == 0 && D[i] != "") { s = i; break }
			if (s > 0) {
				e = s
				while (e < n && D[e + 1] == 0) e++
				mi = s; gm = -1
				for (i = s; i <= e; i++) {
					if (TP[i] != "null" && TP[i] + 0 < TP[mi] + 0) mi = i
					if (i <= ng && G[i] != "null" && G[i] + 0 > gm) gm = G[i] + 0
				}
				if (TP[mi] != "null" && TP[mi] != "") night = sprintf("%.1f", TP[mi]) " " hh(mi, 0) " " ((gm < 0) ? "-" : sprintf("%.0f", gm))
			}
			printf "W_GOOD=\"%s\"\nW_GOOD_TMR=%d\nW_NIGHT=\"%s\"\n", good, tmr, night
		}'
}

# Per-hour series for the precipitation boxes (hour, probability, amount in mm with one
# decimal, wet flag, snow flag), the first wet hour, the hour that wet run ends (empty if it
# outlasts the window), the max probability, the total amount (W_RAIN_TOT, mm) and whether
# most wet hours bring snow (W_SNOW_MAJ=1), as W_* lines.
# wx_rain TIMES PROBS AMTS CODES SNOWS (comma separated hourly arrays)
wx_rain() {
	awk -v times="$1" -v probs="$2" -v amts="$3" -v codes="$4" -v snows="$5" \
		-v thr="$RAIN_PROBABILITY" '
		BEGIN {
			n = split(times, t, ","); split(probs, p, ","); split(amts, a, ",")
			split(codes, c, ","); split(snows, s, ",")
			hours = ""; ps = ""; ams = ""; wets = ""; sns = ""; at = ""; stop = ""; maxp = 0; nsn = 0; nrn = 0; tot = 0
			for (i = 1; i <= n; i++) {
				gsub(/"/, "", t[i]); hr = substr(t[i], 12, 5)
				pv = (p[i] == "null") ? 0 : p[i] + 0
				av = (a[i] == "null") ? 0 : a[i] + 0
				cv = (c[i] == "null") ? 0 : c[i] + 0
				sv = (s[i] == "null") ? 0 : s[i] + 0
				wet = (pv >= thr || av >= 0.1) ? 1 : 0
				sn = ((cv >= 71 && cv <= 77) || cv == 85 || cv == 86 || sv > 0) ? 1 : 0
				if (wet) { if (sn) nsn++; else nrn++ }
				if (pv > maxp) maxp = pv
				if (at == "" && wet) at = hr
				else if (at != "" && stop == "" && !wet) stop = hr
				sep = (i > 1) ? " " : ""
				hours = hours sep hr
				ps = ps sep sprintf("%d", pv)
				ams = ams sep sprintf("%.1f", av)
				tot += av
				wets = wets sep wet
				sns = sns sep sn
			}
			printf "W_HOURS=\"%s\"\nW_PROBS=\"%s\"\nW_WET=\"%s\"\nW_SNOWY=\"%s\"\n", hours, ps, wets, sns
			printf "W_AMTS=\"%s\"\nW_RAIN_TOT=%.1f\n", ams, tot
			printf "W_RAIN_AT=\"%s\"\nW_RAIN_END=\"%s\"\nW_RAIN_MAXP=%d\nW_SNOW_MAJ=%d\n", at, stop, maxp, (nsn > nrn) ? 1 : 0
		}'
}

# Write the parsed forecast (temp, code, ..., rain, days) to $WEATHER_ENV atomically.
# wx_save SOURCE: om (Open-Meteo) or met (MET Norway, the fallback).
wx_save() {
	{
		echo "W_TEMP=$temp"
		echo "W_CODE=$code"
		echo "W_PRECIP=${precip:-0}"
		echo "W_IS_DAY=${is_day:-1}"
		echo "W_CLOUD=${cloud:-}"
		echo "W_FEELS=${feels:-}"
		echo "W_WIND=${wind:-}"
		echo "W_GUST=${gust:-}"
		echo "W_TMAX=$tmax"
		echo "W_TMIN=$tmin"
		echo "W_SUNRISE=$sunrise"
		echo "W_SUNSET=$sunset"
		echo "W_UV=$uv"
		echo "W_HUM=$hum"
		echo "W_PRESS=$press"
		echo "W_PRESS_TR=$ptr"
		echo "W_PRESS_D=$ptd"
		echo "$rain"
		echo "$days"
		echo "$glance"
		echo "W_SOURCE=$1"
		echo "W_FETCHED=$(date +%s)"
	} >"$WEATHER_ENV.tmp" && mv "$WEATHER_ENV.tmp" "$WEATHER_ENV"
}

# Fetch the forecast and atomically rewrite $WEATHER_ENV. Returns non-zero on failure.
fetch_weather() {
	mkdir -p "$STATE"
	tz_enc=$(echo "$TZ_IANA" | sed 's#/#%2F#g')
	url="http://api.open-meteo.com/v1/forecast?latitude=$LATITUDE&longitude=$LONGITUDE"
	url="$url&current=temperature_2m,weather_code,precipitation,is_day,cloud_cover,cloud_cover_low,cloud_cover_mid,cloud_cover_high,apparent_temperature,wind_speed_10m,wind_gusts_10m,relative_humidity_2m,pressure_msl"
	url="$url&hourly=precipitation_probability,precipitation,weather_code,snowfall,pressure_msl,temperature_2m,wind_gusts_10m,is_day"
	url="$url&daily=temperature_2m_max,temperature_2m_min,weather_code,precipitation_probability_max,sunrise,sunset,uv_index_max,wind_gusts_10m_max"
	# 36 hours (v2.069) for the portrait's "today at a glance" (good hours outside, tonight); the
	# precipitation boxes still use only the first RAIN_LOOKAHEAD_HOURS (harr).
	fh=36
	[ "${RAIN_LOOKAHEAD_HOURS:-12}" -gt "$fh" ] && fh=$RAIN_LOOKAHEAD_HOURS
	url="$url&forecast_days=6&forecast_hours=$fh&timezone=$tz_enc"
	[ -n "$MODEL" ] && url="$url&models=$MODEL"

	json=$STATE/weather.json
	if ! curl -s -f -m 20 -o "$json.tmp" "$url"; then
		log "weather: fetch failed"
		return 1
	fi
	mv "$json.tmp" "$json"

	cur=$(json_obj "$json" current)
	hourly=$(json_obj "$json" hourly)
	daily=$(json_obj "$json" daily)

	temp=$(json_num "$cur" temperature_2m)
	code=$(json_num "$cur" weather_code)
	precip=$(json_num "$cur" precipitation)
	is_day=$(json_num "$cur" is_day)
	cloud=$(json_num "$cur" cloud_cover)
	cloud_low=$(json_num "$cur" cloud_cover_low)
	cloud_mid=$(json_num "$cur" cloud_cover_mid)
	cloud_high=$(json_num "$cur" cloud_cover_high)
	feels=$(json_num "$cur" apparent_temperature)
	wind=$(json_num "$cur" wind_speed_10m)
	gust=$(json_num "$cur" wind_gusts_10m)
	hum=$(json_num "$cur" relative_humidity_2m)
	press=$(json_num "$cur" pressure_msl)
	if [ -z "$temp" ] || [ -z "$code" ]; then
		log "weather: unexpected response: $(cut -c1-300 "$json" 2>/dev/null)"
		return 1
	fi

	# The model code says "overcast" (3) too often. When the sky codes 1-3 are reported, use
	# the cloud cover (%) instead: under 20 clear, under 45 mostly clear, under 80 partly cloudy.
	# CLOUD_REFINE=2 counts only the low and mid clouds (high, thin cirrus is ignored), combined
	# as overlapping at random: low + mid - low*mid/100. Falls back to the total cover.
	raw_code=$code
	sky=$cloud
	if [ "${CLOUD_REFINE:-2}" = 2 ] && [ -n "$cloud_low" ] && [ -n "$cloud_mid" ]; then
		l=${cloud_low%.*}; m=${cloud_mid%.*}
		sky=$((l + m - l * m / 100))
	fi
	if [ "${CLOUD_REFINE:-2}" != 0 ] && [ -n "$sky" ] && [ "$code" -le 3 ] 2>/dev/null; then
		c=${sky%.*}
		if [ "$c" -lt 20 ]; then code=0
		elif [ "$c" -lt 45 ]; then code=1
		elif [ "$c" -lt 80 ]; then code=2
		else code=3; fi
		# Low clouds (stratus) are what hides the sky. Models spread them thin over their grid
		# cell, so 35% low cover usually looks fully grey from the ground: show it as overcast.
		lo=${cloud_low%.*}
		if [ "${CLOUD_REFINE:-2}" = 2 ] && [ -n "$lo" ] && [ "$lo" -ge "${LOW_OVERCAST:-35}" ]; then code=3; fi
	fi
	# The model code can say overcast (3) or fog while it rains: on 27 Oct icon_seamless gave 3
	# for hours of drizzle. When the code has no precipitation, look at the amount (mm in the
	# last 15 minutes, or this hour) and at this hour's probability, and show drizzle, rain or
	# snow instead: 0.5 mm or more = rain, 0.1 mm = drizzle, nothing but >= 60% = light drizzle.
	hp=$(json_arr "$hourly" precipitation | cut -d, -f1)
	hpop=$(json_arr "$hourly" precipitation_probability | cut -d, -f1)
	hsn=$(json_arr "$hourly" snowfall | cut -d, -f1)
	case $code in
	0 | 1 | 2 | 3 | 45 | 48)
		wet=$(awk -v a="$precip" -v b="$hp" -v p="$hpop" -v sn="$hsn" -v t="$temp" 'BEGIN {
			m = a + 0; if (b + 0 > m) m = b + 0
			snow = (sn + 0 > 0 || t + 0 <= 0)
			if (m >= 0.5) print (snow ? 71 : 61)
			else if (m >= 0.1) print (snow ? 71 : 53)
			else if (p + 0 >= 60) print (snow ? 71 : 51)
		}')
		[ -n "$wet" ] && code=$wet
		;;
	esac
	log "weather: model=${MODEL:-best_match} precip=$precip hour_mm=$hp hour_pop=$hpop% temp=$temp feels=$feels wind=$wind gust=$gust cloud=${cloud}% low=${cloud_low}% mid=${cloud_mid}% high=${cloud_high}% sky=${sky}% model_code=$raw_code shown_code=$code day=$is_day hum=${hum}% press=$press"

	tmax=$(json_arr "$daily" temperature_2m_max | cut -d, -f1)
	tmin=$(json_arr "$daily" temperature_2m_min | cut -d, -f1)
	# Today's sunrise and sunset as HH:MM (sunset also drives the automatic light) and UV index.
	sunrise=$(json_arr "$daily" sunrise | cut -d, -f1 | sed -n 's/.*T\([0-9][0-9]:[0-9][0-9]\).*/\1/p')
	sunset=$(json_arr "$daily" sunset | cut -d, -f1 | sed -n 's/.*T\([0-9][0-9]:[0-9][0-9]\).*/\1/p')
	uv=$(json_arr "$daily" uv_index_max | cut -d, -f1)
	case $uv in null | "") uv="" ;; *) uv=$(round "$uv") ;; esac
	[ -n "$hum" ] && hum=$(round "$hum")
	press_trend
	# What the barometer says for the next hours (v2.067): the forecast pressure four hours on
	# (the 5th hourly value; the 1st is this hour) against the current one. Rising 1 hPa or more
	# = fair weather, falling 1 hPa or more = bad weather, else steady. Without it (or with MET
	# Norway) the trend of the last three hours says the same.
	pfc=$(json_arr "$hourly" pressure_msl | cut -d, -f5)
	case $pfc in
	"" | null) ;;
	*) [ -n "$press" ] && ptr=$(awk -v a="$press" -v b="$pfc" 'BEGIN { d = b - a; print (d >= 1) ? 1 : (d <= -1) ? 3 : 2 }')
		# The change in hPa (signed, rounded), for the landscape pressure box.
		ptd=$(awk -v a="$press" -v b="$pfc" 'BEGIN { d = b - a; printf "%d", (d < 0) ? d - 0.5 : d + 0.5 }')
		log "pressure: now $press, in 4 h $pfc hPa, outlook $ptr, change $ptd" ;;
	esac

	# The next five days (today, the first entry, is skipped): weekday names and day of the
	# month (computed here; BusyBox date cannot parse dates), weather codes, rounded high/low
	# and the day's highest precipitation probability.
	days=$(wx_days "$(json_arr "$daily" time)" "$(json_arr "$daily" weather_code)" \
		"$(json_arr "$daily" temperature_2m_max)" "$(json_arr "$daily" temperature_2m_min)" \
		"$(json_arr "$daily" precipitation_probability_max)" "$(json_arr "$daily" wind_gusts_10m_max)")

	# Per-hour series for the precipitation chart (hour, probability, wet flag, snow flag), the
	# first wet hour, the hour that wet run ends (empty if it outlasts the window), the max
	# probability, and whether most wet hours bring snow (W_SNOW_MAJ=1).
	rain=$(wx_rain "$(harr time)" "$(harr precipitation_probability)" \
		"$(harr precipitation)" "$(harr weather_code)" "$(harr snowfall)")

	# Portrait "today at a glance" (v2.069): good hours outside and tonight, over 36 hours.
	glance=$(wx_glance "$(json_arr "$hourly" time)" "$(json_arr "$hourly" temperature_2m)" \
		"$(json_arr "$hourly" wind_gusts_10m)" "$(json_arr "$hourly" is_day)" \
		"$(json_arr "$hourly" precipitation_probability)" "$(json_arr "$hourly" precipitation)" \
		"$(json_arr "$hourly" weather_code)")

	wx_save om
	return 0
}

# --- Fallback forecast: MET Norway ---------------------------------------------
# When Open-Meteo does not answer but the network works, the forecast comes from MET Norway
# (api.met.no locationforecast 2.0 "complete", free, no key). Its terms ask for a User-Agent
# that names the app and at most 4 decimals in the coordinates. The answer is in UTC, one
# entry an hour for about 2.5 days, then every 6 hours. Its weather symbols ("rain",
# "partlycloudy_day") are mapped to the WMO codes used everywhere else, and sunrise and sunset
# (not in this API) are computed. Saved like an Open-Meteo forecast, with W_SOURCE=met.
MET_UA_DEFAULT="MeteoAlarmKindle/$VERSION github.com/viorelrb-alt/meteo-alarm-kindle-ro"

fetch_met() {
	[ "${MET_FALLBACK:-1}" = 1 ] || return 1
	mkdir -p "$STATE"
	mlat=$(awk -v v="$LATITUDE" 'BEGIN { printf "%.4f", v }')
	mlon=$(awk -v v="$LONGITUDE" 'BEGIN { printf "%.4f", v }')
	mj=$STATE/met.json
	via=""
	# HTTPS first (plain HTTP is only a redirect there); without certificate checks, as the
	# Kindle's certificate list is old. Plain HTTP as a last try.
	for u in "https://api.met.no/weatherapi/locationforecast/2.0/complete?lat=$mlat&lon=$mlon" \
		"http://api.met.no/weatherapi/locationforecast/2.0/complete?lat=$mlat&lon=$mlon"; do
		if curl -s -f -k -L -m 30 -A "${MET_UA:-$MET_UA_DEFAULT}" -o "$mj.tmp" "$u"; then
			via=${u%%:*}
			break
		fi
	done
	if [ -z "$via" ]; then
		log "met: fetch failed over https and http"
		return 1
	fi
	mv "$mj.tmp" "$mj"
	# Local time offset now, in seconds (+0200 -> 7200).
	moff=$(date +%z | awk '{ s = (substr($0, 1, 1) == "-") ? -1 : 1; print s * (substr($0, 2, 2) * 3600 + substr($0, 4, 2) * 60) }')
	# One timeseries entry a line, spaces dropped (the values hold none).
	res=$(tr -d ' \t\r\n' <"$mj" | sed 's/{"time":"/\
{"time":"/g' | awk -v now="$(date +%s)" -v off="$moff" -v lat="$mlat" -v lon="$mlon" -v hours="${RAIN_LOOKAHEAD_HOURS:-12}" '
		function ep(s,  y, mo, d, days) {
			y = substr(s, 1, 4) + 0; mo = substr(s, 6, 2) + 0; d = substr(s, 9, 2) + 0
			if (mo <= 2) { y--; mo += 12 }
			days = 365 * y + int(y / 4) - int(y / 100) + int(y / 400) + int((153 * (mo - 3) + 2) / 5) + d - 719469
			return days * 86400 + substr(s, 12, 2) * 3600 + substr(s, 15, 2) * 60
		}
		# Local date "YYYY-MM-DDTHH:MM" of local epoch seconds (days since 1970 to y-m-d).
		function lstr(le,  z, era, doe, yoe, y, doy, mp, d, m, mi) {
			z = int(le / 86400) + 719468; era = int(z / 146097); doe = z - era * 146097
			yoe = int((doe - int(doe / 1460) + int(doe / 36524) - int(doe / 146096)) / 365)
			y = yoe + era * 400; doy = doe - (365 * yoe + int(yoe / 4) - int(yoe / 100))
			mp = int((5 * doy + 2) / 153); d = doy - int((153 * mp + 2) / 5) + 1
			m = (mp < 10) ? mp + 3 : mp - 9; if (m <= 2) y++
			mi = int((le % 86400) / 60)
			return sprintf("%04d-%02d-%02dT%02d:%02d", y, m, d, int(mi / 60), mi % 60)
		}
		# The part of an entry after "NAME":{ up to the next block.
		function sect(r, n,  i, s, j) {
			i = index(r, "\"" n "\":{"); if (i == 0) return ""
			s = substr(r, i + length(n) + 3)
			j = index(s, "\"next_"); if (j > 0) s = substr(s, 1, j - 1)
			return s
		}
		function num(s, k) {
			if (!match(s, "\"" k "\":-?[0-9.]+")) return ""
			return substr(s, RSTART + length(k) + 3, RLENGTH - length(k) - 3) + 0
		}
		function symb(s) {
			if (!match(s, "\"symbol_code\":\"[a-z_]+\"")) return ""
			return substr(s, RSTART + 15, RLENGTH - 16)
		}
		# MET symbol -> WMO code (higher = worse, as Open-Meteo daily codes).
		function wmo(y) {
			sub(/_(day|night|polartwilight)$/, "", y)
			if (y == "") return -1
			if (index(y, "thunder")) return 95
			if (y == "clearsky") return 0
			if (y == "fair") return 1
			if (y == "partlycloudy") return 2
			if (y == "cloudy") return 3
			if (y == "fog") return 45
			if (y == "lightrain") return 61
			if (y == "rain") return 63
			if (y == "heavyrain") return 65
			if (y == "lightrainshowers") return 80
			if (y == "rainshowers") return 81
			if (y == "heavyrainshowers") return 82
			if (y ~ /^lightsleet/) return 68
			if (y ~ /sleet/) return 69
			if (y == "lightsnow") return 71
			if (y == "snow") return 73
			if (y == "heavysnow") return 75
			if (y ~ /^heavysnowshowers/) return 86
			if (y ~ /snowshowers/) return 85
			return 3
		}
		# A probability when MET gives none (outside the Nordic area): from the amount.
		function popof(p, a) {
			if (p != "") return p
			if (a == "") return 0
			return (a >= 1) ? 90 : (a >= 0.1) ? 70 : (a > 0) ? 30 : 0
		}
		/^\{"time":"/ {
			t = ep(substr($0, 10, 20)); if (t == 0) next
			ins = sect($0, "instant"); h1 = sect($0, "next_1_hours"); h6 = sect($0, "next_6_hours")
			n++; T[n] = t
			TA[n] = num(ins, "air_temperature")
			if (h1 != "") { S1[n] = symb(h1); A1[n] = num(h1, "precipitation_amount"); P1[n] = num(h1, "probability_of_precipitation") }
			if (h6 != "") { S6[n] = symb(h6); A6[n] = num(h6, "precipitation_amount"); P6[n] = num(h6, "probability_of_precipitation")
				X6[n] = num(h6, "air_temperature_max"); N6[n] = num(h6, "air_temperature_min") }
			if (cur == 0 || t <= now + 1800) {
				{
					cur = n; c_t = TA[n]; c_p = num(ins, "air_pressure_at_sea_level"); c_c = num(ins, "cloud_area_fraction")
					c_h = num(ins, "relative_humidity"); c_w = num(ins, "wind_speed"); c_g = num(ins, "wind_speed_of_gust")
					c_l = num(ins, "cloud_area_fraction_low"); c_m = num(ins, "cloud_area_fraction_medium")
				}
			}
		}
		END {
			if (n == 0 || c_t == "") { print "MET_OK=0"; exit }
			ld = int((now + off) / 86400)
			nowm = int(((now + off) % 86400) / 60)
			printf "mdoy=%d\nnowm=%d\n", ld - int(ep(substr(lstr(now + off), 1, 4) "-01-01T00:00") / 86400) + 1, nowm
			# Now: the current hour.
			cs = S1[cur]; if (cs == "") cs = S6[cur]
			cc = wmo(cs)
			if (cs ~ /_day$/) isd = 1; else if (cs ~ /_(night|polartwilight)$/) isd = 0; else isd = ""
			pr = A1[cur]; if (pr == "") pr = 0
			printf "temp=%.1f\ncode=%d\nprecip=%.1f\nis_day=%s\ncloud=%.0f\nmws=%s\nwind=%.1f\nhum=%.0f\npress=%s\nmsym=%s\nmlow=%s\nmmid=%s\n", c_t, cc, pr, isd, c_c, c_w, c_w * 3.6, c_h, c_p, cs, c_l, c_m
			# Gusts (m/s) are not always in the answer: empty then, so no wind icon.
			if (c_g == "") print "gust="; else printf "gust=%.1f\n", c_g * 3.6
			# Next 12 hours (entries with a 1-hour block), for the chart.
			k = 0; ht = ""; hp = ""; ha_ = ""; hc = ""; hs = ""
			for (i = cur; i <= n && k < hours; i++) {
				if (S1[i] == "") continue
				sp = (k > 0) ? "," : ""
				ht = ht sp "\"" lstr(T[i] + off) "\""
				hp = hp sp popof(P1[i], A1[i])
				# No parenthesised term right after a variable (BusyBox awk calls it).
				av = (A1[i] == "") ? 0 : A1[i]; sv = (S1[i] ~ /snow/) ? 0.1 : 0
				ha_ = ha_ sp av
				hc = hc sp wmo(S1[i])
				hs = hs sp sv
				k++
			}
			printf "h_t=%s\nh_p=%s\nh_a=%s\nh_c=%s\nh_s=%s\n", ht, hp, ha_, hc, hs
			# Days: today and the next 5 (local dates). High / low from the hourly temperatures
			# and the 6-hour highs and lows; the worst symbol of the daytime blocks (06-18).
			for (i = 1; i <= n; i++) {
				le = T[i] + off; dd = int(le / 86400) - ld; if (dd < 0 || dd > 5) continue
				hr = int((le % 86400) / 3600)
				v = TA[i]; if (v != "") { if (!(dd in HI) || v > HI[dd]) HI[dd] = v; if (!(dd in LO) || v < LO[dd]) LO[dd] = v }
				v = X6[i]; if (v != "" && (!(dd in HI) || v > HI[dd])) HI[dd] = v
				v = N6[i]; if (v != "" && (!(dd in LO) || v < LO[dd])) LO[dd] = v
				sy = S6[i]; if (sy == "") sy = S1[i]
				if (sy != "") {
					w = wmo(sy)
					if (hr >= 6 && hr <= 18) { if (!(dd in DC) || w > DC[dd]) DC[dd] = w }
					else if (!(dd in NC) || w > NC[dd]) NC[dd] = w
				}
				pv = (S6[i] != "") ? popof(P6[i], A6[i]) : popof(P1[i], A1[i])
				if (!(dd in PP) || pv > PP[dd]) PP[dd] = pv
			}
			dt = ""; dc = ""; dx = ""; dn = ""; dp = ""
			for (dd = 0; dd <= 5; dd++) {
				if (!(dd in HI)) continue
				if (!(dd in DC)) DC[dd] = (dd in NC) ? NC[dd] : -1
				sp = (dt == "") ? "" : ","
				dt = dt sp "\"" substr(lstr((ld + dd) * 86400), 1, 10) "\""
				dc = dc sp DC[dd]; dx = dx sp HI[dd]; dn = dn sp LO[dd]; dp = dp sp PP[dd]
			}
			printf "d_t=%s\nd_c=%s\nd_x=%s\nd_n=%s\nd_p=%s\ntmax=%s\ntmin=%s\nMET_OK=1\n", dt, dc, dx, dn, dp, HI[0], LO[0]
		}')
	MET_OK=0
	eval "$res"
	if [ "$MET_OK" != 1 ]; then
		log "met: unexpected response: $(cut -c1-300 "$mj" 2>/dev/null)"
		return 1
	fi
	# Trigonometry and exp() in awk calls of their own: should a BusyBox awk lack its math
	# functions, only these fail. Sunrise / sunset today (NOAA approximation, local HH:MM; else
	# the last known ones) and the feels-like temperature as Open-Meteo computes it (Steadman).
	sunrise="" sunset=""
	sun=$(awk -v doy="$mdoy" -v lat="$mlat" -v lon="$mlon" -v off="$moff" 'BEGIN {
		pi = 3.14159265; g = 2 * pi / 365 * (doy - 1)
		eqt = 229.18 * (0.000075 + 0.001868 * cos(g) - 0.032077 * sin(g) - 0.014615 * cos(2 * g) - 0.040849 * sin(2 * g))
		dec = 0.006918 - 0.399912 * cos(g) + 0.070257 * sin(g) - 0.006758 * cos(2 * g) + 0.000907 * sin(2 * g) - 0.002697 * cos(3 * g) + 0.00148 * sin(3 * g)
		la = lat * pi / 180
		x = cos(90.833 * pi / 180) / (cos(la) * cos(dec)) - sin(la) / cos(la) * sin(dec) / cos(dec)
		if (x > 1) x = 1
		if (x < -1) x = -1
		ha = atan2(sqrt(1 - x * x), x) * 180 / pi
		r = 720 - 4 * (lon + ha) - eqt + off / 60; s = 720 - 4 * (lon - ha) - eqt + off / 60
		printf "%02d:%02d %02d:%02d %d %d\n", int(r / 60), int(r % 60), int(s / 60), int(s % 60), r, s
	}' 2>/dev/null)
	if [ -n "$sun" ]; then
		set -- $sun
		sunrise=$1 sunset=$2
		[ -n "$is_day" ] || { [ "$nowm" -ge "$3" ] && [ "$nowm" -lt "$4" ] && is_day=1 || is_day=0; }
	else
		sunrise=$(sed -n 's/^W_SUNRISE=//p' "$WEATHER_ENV" 2>/dev/null)
		sunset=$(sed -n 's/^W_SUNSET=//p' "$WEATHER_ENV" 2>/dev/null)
	fi
	[ -n "$is_day" ] || is_day=$(sed -n 's/^W_IS_DAY=//p' "$WEATHER_ENV" 2>/dev/null)
	feels=$(awk -v t="$temp" -v h="$hum" -v w="$mws" 'BEGIN {
		e = h / 100 * 6.105 * exp(17.27 * t / (237.7 + t)); printf "%.1f", t + 0.33 * e - 0.70 * w - 4.00 }' 2>/dev/null)
	uv="" raw_code=$code sky="" glance=""
	log "met: via $via, symbol=$msym temp=$temp feels=$feels wind=$wind gust=$gust cloud=${cloud}% low=${mlow}% mid=${mmid}% shown_code=$code day=$is_day hum=${hum}% press=$press sun=$sunrise-$sunset"
	press_trend
	rain=$(wx_rain "$h_t" "$h_p" "$h_a" "$h_c" "$h_s")
	days=$(wx_days "$d_t" "$d_c" "$d_x" "$d_n" "$d_p")
	wx_save met
	return 0
}

# --- Network: fallback, Wi-Fi restart, slower retries ------------------------------
# get_weather: Open-Meteo, else MET Norway. NET_DOWN=1 when both failed (no network at all,
# as on 2 Nov 04:37-08:59, when every request failed until the app was restarted).
get_weather() {
	NET_DOWN=0
	fetch_weather && return 0
	fetch_met && return 0
	NET_DOWN=1
	return 1
}

# Wi-Fi state for the log: connection manager state, wireless switch, IP address, gateway.
wifi_state() {
	ws_cm=$(lipc-get-prop com.lab126.wifid cmState 2>/dev/null)
	ws_en=$(lipc-get-prop com.lab126.cmd wirelessEnable 2>/dev/null)
	ws_ip=$(ifconfig wlan0 2>/dev/null | sed -n 's/.*inet addr:\([0-9.]*\).*/\1/p')
	ws_gw=$(route -n 2>/dev/null | awk '$1 == "0.0.0.0" { print $2; exit }')
	echo "cmState=${ws_cm:-?} wireless=${ws_en:-?} ip=${ws_ip:-none} gw=${ws_gw:-none}"
}

# Switch the Wi-Fi off and on again (WIFI_RESTART=1) and wait up to 60 s for a connection.
# The framework, which normally reconnects, is stopped while the app runs; restarting the app
# started it for a moment, which is likely why that fixed the 2 Nov outage. Three ways in turn,
# one per restart: the connection manager's wireless switch, the Wi-Fi daemon, and restarting
# the connection manager itself. Each step goes to the log.
WIFI_N=0
wifi_restart() {
	[ "${WIFI_RESTART:-1}" = 1 ] || return 1
	WIFI_N=$((WIFI_N + 1))
	wr_how=$(((WIFI_N - 1) % 3 + 1))
	log "wifi: restart $WIFI_N (way $wr_how), before: $(wifi_state)"
	touch "$STATE/wifirestart"
	refresh_status
	case $wr_how in
	1)
		lipc-set-prop com.lab126.cmd wirelessEnable 0 >/dev/null 2>&1
		sleep 5
		lipc-set-prop com.lab126.cmd wirelessEnable 1 >/dev/null 2>&1
		;;
	2)
		lipc-set-prop com.lab126.wifid enable 0 >/dev/null 2>&1
		sleep 5
		lipc-set-prop com.lab126.wifid enable 1 >/dev/null 2>&1
		;;
	*)
		restart cmd >/dev/null 2>&1 || { stop cmd >/dev/null 2>&1; sleep 2; start cmd >/dev/null 2>&1; }
		sleep 5
		lipc-set-prop com.lab126.cmd wirelessEnable 1 >/dev/null 2>&1
		;;
	esac
	wr_t=0 wr_ok=1
	while [ "$wr_t" -lt 60 ]; do
		sleep 5
		wr_t=$((wr_t + 5))
		if [ "$(lipc-get-prop com.lab126.wifid cmState 2>/dev/null)" = CONNECTED ]; then
			wr_ok=0
			sleep 3 # DHCP and DNS
			break
		fi
	done
	rm -f "$STATE/wifirestart"
	if [ "$wr_ok" = 0 ]; then
		log "wifi: connected after ${wr_t}s: $(wifi_state)"
	else
		log "wifi: not connected after ${wr_t}s: $(wifi_state)"
	fi
	refresh_status
	return $wr_ok
}

# Minutes to wait after the Nth failed round with no network: 2, 5, 10, 15, then 30
# (NET_RETRY_MINUTES). Before, it was tried again every minute.
net_wait() {
	set -- $1 ${NET_RETRY_MINUTES:-2 5 10 15 30}
	nw_n=$1
	shift
	while [ "$nw_n" -gt 1 ] && [ $# -gt 1 ]; do
		shift
		nw_n=$((nw_n - 1))
	done
	echo "$1"
}

# One fetch round (when $next_fetch is due): the weather only (2.070). On success the next round
# comes after WEATHER_MINUTES. The warnings and the air quality have their own times
# (next_warn, next_pollen, see extras_round): they are asked for after the weather is on the
# screen, and at once ("all") only for a new city, a manual refresh and when the network is
# back. On failure: up to 3 retries 15 s apart (the Wi-Fi is often not up right after start);
# then, with no network at all, the Wi-Fi is restarted (at most every 10 minutes) and the next
# rounds wait longer and longer (net_wait).
fetch_round() {
	fr_now=$(date +%s)
	if get_weather; then
		if [ "$net_fail" -gt 0 ] || [ "$fail_n" -gt 0 ]; then
			log "net: back after $((fail_n + net_fail)) failed tries"
			last_ntp=0 # the clock may have drifted meanwhile
		fi
		# The network was down: warnings and air at once (after the weather is drawn).
		if [ "$1" = all ] || [ "$net_fail" -gt 0 ]; then
			next_warn=0 next_pollen=0 warn_fail=0
		fi
		fail_n=0 net_fail=0
		last_fetch=$fr_now
		next_fetch=$((fr_now + $(weather_minutes) * 60 - 30))
		return 0
	fi
	if [ "$fail_n" -lt 3 ]; then
		fail_n=$((fail_n + 1))
		next_fetch=$((fr_now + 15))
		log "weather: retry $fail_n in 15 s"
		return 1
	fi
	net_fail=$((net_fail + 1))
	if [ "$NET_DOWN" = 1 ] && [ $((fr_now - last_wifi)) -ge 600 ]; then
		last_wifi=$fr_now
		if wifi_restart && get_weather; then
			log "net: back after the Wi-Fi restart"
			fail_n=0 net_fail=0 last_ntp=0
			last_fetch=$(date +%s)
			next_fetch=$((last_fetch + $(weather_minutes) * 60 - 30))
			next_warn=0 next_pollen=0 warn_fail=0
			return 0
		fi
	fi
	fr_wait=$(net_wait "$net_fail")
	next_fetch=$(($(date +%s) + fr_wait * 60))
	if [ "$NET_DOWN" = 1 ]; then
		log "net: no network ($net_fail rounds), next try in $fr_wait min"
	else
		log "weather: both sources failed ($net_fail rounds), next try in $fr_wait min"
	fi
	return 1
}

# After new weather data: redraw the whole screen when something on it changed (draw 1, with
# the flash, when it is also long since the last one), else only the rotating box or nothing
# more than the clock and status texts. Not under a pop-up.
redraw_after_fetch() {
	[ -f "$STATE/picker" ] || [ -f "$STATE/menu" ] && return 0
	if screen_changed; then draw "${SC_FLASH:-0}"
	elif box_changed; then draw_box
	else draw_partial; fi
}

# The warnings and the air quality (2.070), after the weather is on the screen. Warnings: every
# WARN_MINUTES (0 = never on their own); after a failed request one retry in 5 minutes, then
# back to WARN_MINUTES. The old warnings stay on the screen until new ones come (draw_warn_band
# notes it when they are over 2 hours old). Air quality and pollen: every POLLEN_MINUTES.
# next_warn / next_pollen = 0 asks for them at once.
extras_due() {
	[ "$fail_n" = 0 ] && [ "$net_fail" = 0 ] && [ -f "$WEATHER_ENV" ] || return 1
	ed_now=$(date +%s)
	[ "$ed_now" -ge "$next_pollen" ] && return 0
	[ "${WARNINGS:-1}" = 1 ] && [ "${WARN_MINUTES:-30}" -gt 0 ] && [ "$ed_now" -ge "$next_warn" ] && return 0
	return 1
}

extras_round() {
	ex_got=0
	if [ "${WARNINGS:-1}" = 1 ] && [ "${WARN_MINUTES:-30}" -gt 0 ] && [ "$(date +%s)" -ge "$next_warn" ]; then
		if fetch_warnings; then
			warn_fail=0
			next_warn=$(($(date +%s) + ${WARN_MINUTES:-30} * 60 - 30))
			ex_got=1
		elif [ "$warn_fail" = 0 ]; then
			warn_fail=1
			next_warn=$(($(date +%s) + 300))
			log "warn: retry in 5 min"
		else
			warn_fail=0
			next_warn=$(($(date +%s) + ${WARN_MINUTES:-30} * 60 - 30))
			log "warn: failed twice, next try in ${WARN_MINUTES:-30} min"
		fi
	fi
	if [ "$(date +%s)" -ge "$next_pollen" ]; then
		if fetch_air; then
			next_pollen=$(($(date +%s) + ${POLLEN_MINUTES:-60} * 60 - 30))
			ex_got=1
		else
			next_pollen=$(($(date +%s) + 300))
		fi
	fi
	# Redraw only when what the screen shows has changed.
	[ "$ex_got" = 1 ] && redraw_after_fetch
	return 0
}

# The Open-Meteo air quality service (CAMS): the UV index now (the weather model, ICON, has
# none: its uv_index_max is null), the European air quality index (0-100+) and pollen (Europe,
# in season, POLLEN=1). Kept in $POLLEN_ENV: AIR_UV, AIR_AQI (empty: no data), POLLEN_LVL
# 1 low .. 4 very high, 0 no data, and POLLEN_PLANT, the plant with the highest level.
POLLEN_ENV=$STATE/pollen.env

fetch_air() {
	url="http://air-quality-api.open-meteo.com/v1/air-quality?latitude=$LATITUDE&longitude=$LONGITUDE"
	url="$url&current=uv_index,european_aqi"
	[ "${POLLEN:-1}" = 1 ] && url="$url,alder_pollen,birch_pollen,grass_pollen,mugwort_pollen,olive_pollen,ragweed_pollen"
	pj=$STATE/pollen.json
	if ! curl -s -f -m 20 -o "$pj.tmp" "$url"; then
		log "air: fetch failed"
		return 1
	fi
	mv "$pj.tmp" "$pj"
	pc=$(json_obj "$pj" current)
	# Levels by grains/m3: trees 15/90/1500, grasses 5/20/200, weeds 10/50/500.
	res=$(echo "$pc" | awk -F, '
		BEGIN {
			split("alder birch olive grass mugwort ragweed", plant, " ")
			t1["alder"] = 15; t2["alder"] = 90; t3["alder"] = 1500
			t1["birch"] = 15; t2["birch"] = 90; t3["birch"] = 1500
			t1["olive"] = 15; t2["olive"] = 90; t3["olive"] = 1500
			t1["grass"] = 5; t2["grass"] = 20; t3["grass"] = 200
			t1["mugwort"] = 10; t2["mugwort"] = 50; t3["mugwort"] = 500
			t1["ragweed"] = 10; t2["ragweed"] = 50; t3["ragweed"] = 500
		}
		{
			best = 0; bp = ""; bv = -1; seen = 0; uv = ""; aqi = ""
			for (i = 1; i <= NF; i++) {
				split($i, kv, ":"); k = kv[1]; v = kv[2]; gsub(/"/, "", k); sub(/_pollen$/, "", k)
				if (k == "uv_index" && v != "null" && v != "") { uv = sprintf("%.0f", v); continue }
				if (k == "european_aqi" && v != "null" && v != "") { aqi = sprintf("%.0f", v); continue }
				if (!(k in t1) || v == "null" || v == "") continue
				v += 0; seen = 1
				lv = (v < t1[k]) ? 1 : (v < t2[k]) ? 2 : (v < t3[k]) ? 3 : 4
				if (lv > best || (lv == best && v > bv)) { best = lv; bp = k; bv = v }
			}
			if (!seen) best = 0
			if (bv <= 0) bp = ""
			printf "AIR_UV=%s\nAIR_AQI=%s\nPOLLEN_LVL=%d\nPOLLEN_PLANT=%s\n", uv, aqi, best, bp
		}')
	echo "$res" >"$POLLEN_ENV.tmp" && mv "$POLLEN_ENV.tmp" "$POLLEN_ENV"
	log "air: $(echo "$res" | tr '\n' ' ')"
	return 0
}
# --- Weather warnings (MeteoAlarm) -------------------------------------------
# The country's feed lists the warnings of every county. The chosen place's county comes from
# cities.txt (WARN_AREA overrides it). The two highest warnings active now or starting within
# 24 h are kept in $WARN_ENV: level (1 yellow, 2 orange, 3 red), type, start and end (epoch s).
WARN_ENV=$STATE/warn.env

# Lower case without Romanian diacritics, so "Călărași" matches "Calarasi".
fold_ro() {
	# One expression per letter: BusyBox sed matches bytes, so no [ăâ] brackets.
	sed 's/ă/a/g; s/â/a/g; s/Ă/a/g; s/Â/a/g; s/î/i/g; s/Î/i/g; s/ș/s/g; s/ş/s/g; s/Ș/s/g; s/Ş/s/g; s/ț/t/g; s/ţ/t/g; s/Ț/t/g; s/Ţ/t/g' | tr 'A-Z' 'a-z'
}

warn_area() {
	if [ -n "$WARN_AREA" ]; then
		echo "$WARN_AREA"
	else
		awk -F'|' -v t="$PLACE" '$1 != "*" && $2 == t { print $1; exit }' "$CITIES" 2>/dev/null
	fi
}


fetch_warnings() {
	[ "${WARNINGS:-1}" = 1 ] || return 0
	area=$(warn_area)
	[ -n "$area" ] || area=$PLACE
	key=$(echo "$area" | fold_ro)
	feed=$STATE/warn.xml
	via=""
	wt0=$(date +%s)
	# 2.070: 15 s when old warnings are saved (they stay on the screen if this fails), 30 s when
	# there are none. The feed got slow and unreliable (12-44 s for a request, 37 of 70 failed).
	if [ -s "$WARN_ENV" ]; then wm=15; else wm=30; fi
	# Plain HTTP first (the Kindle's curl is old); HTTPS without certificate checks as a fallback,
	# but not after a time-out (curl 28: the server is slow, not the protocol).
	for wsch in http https; do
		curl -s -f -k -L -m "$wm" -o "$feed.tmp" "$wsch://${WARN_FEED:-feeds.meteoalarm.org/feeds/meteoalarm-legacy-atom-romania}"
		wcurl=$?
		if [ "$wcurl" = 0 ]; then
			via=$wsch
			break
		fi
		[ "$wcurl" = 28 ] && break
	done
	if [ -z "$via" ]; then
		rm -f "$feed.tmp"
		log "warn: fetch failed (curl $wcurl over $wsch) în $(($(date +%s) - wt0)) s"
		return 1
	fi
	mv "$feed.tmp" "$feed"
	# One <entry> a line; title "Orange Wind Warning issued for Romania - ...", times like
	# 2026-10-25T13:00:00+00:00 turned into epoch seconds by hand (BusyBox awk has no mktime).
	# Warnings of the same level and type are merged (earliest start, latest end; the feed also
	# repeats a warning as updates). The two highest are kept: WARN1_* and WARN2_*.
	res=$(tr '\n\r' '  ' <"$feed" | fold_ro | sed 's/<entry/\
<entry/g' | awk -v key="$key" -v now="$(date +%s)" '
		function tag(n,  s) {
			if (!match($0, "<" n "[^>]*>[^<]*</" n ">")) return ""
			s = substr($0, RSTART, RLENGTH); sub(/^<[^>]*>/, "", s); sub(/<.*$/, "", s); return s
		}
		function ep(s,  y, mo, d, z, off, days) {
			if (s == "") return 0
			y = substr(s, 1, 4) + 0; mo = substr(s, 6, 2) + 0; d = substr(s, 9, 2) + 0
			off = 0; z = substr(s, 20, 1)
			if (z == "+" || z == "-") { off = (substr(s, 21, 2) * 60 + substr(s, 24, 2)) * 60; if (z == "-") off = -off }
			if (mo <= 2) { y--; mo += 12 }
			days = 365 * y + int(y / 4) - int(y / 100) + int(y / 400) + int((153 * (mo - 3) + 2) / 5) + d - 719469
			return days * 86400 + substr(s, 12, 2) * 3600 + substr(s, 15, 2) * 60 - off
		}
		/^<entry/ {
			n++
			a = tag("cap:areadesc")
			# No parenthesised term right after a variable: BusyBox awk would call it as a function.
			if (areas < 4 && index(seen, "|" a "|") == 0) { seen = seen "|" a "|"; sp = areas ? "; " : ""; sample = sample sp a; areas++ }
			if (index(a, key) == 0) next
			t = tag("title"); lv = 0
			if (t ~ /^yellow/) lv = 1; else if (t ~ /^orange/) lv = 2; else if (t ~ /^red/) lv = 3
			if (lv == 0) next
			ty = t; sub(/^[a-z]+ /, "", ty); sub(/ warning.*$/, "", ty); gsub(/ /, "-", ty)
			on = ep(tag("cap:onset")); if (on == 0) on = ep(tag("cap:effective"))
			ex = ep(tag("cap:expires"))
			if (ex <= now || on - now > 86400) next
			m++
			k = lv "|" ty
			if (!(k in fo)) { nk++; keys[nk] = k; kl[nk] = lv; kt[nk] = ty; fo[k] = on; fe[k] = ex }
			else {
				if (on < fo[k]) fo[k] = on
				if (ex > fe[k]) fe[k] = ex
			}
		}
		END {
			# Order: higher level first, then the earlier start.
			for (i = 1; i <= nk; i++) for (j = i + 1; j <= nk; j++) {
				if (kl[j] > kl[i] || (kl[j] == kl[i] && fo[keys[j]] < fo[keys[i]])) {
					x = keys[i]; keys[i] = keys[j]; keys[j] = x
					x = kl[i]; kl[i] = kl[j]; kl[j] = x
					x = kt[i]; kt[i] = kt[j]; kt[j] = x
				}
			}
			# Codes of the same level share one box (2.064): one title, the types listed
			# together ("wind,rain", shown as "VÂNT, PLOI") in the order they start, and the
			# period of the oldest code. WARNi_END is the latest end, so the box stays while any
			# of them lasts. Every code (level, type, period) also goes to WARNE*, for the one
			# bubble that a tap on a box opens (draw_warn_popup): red first, then orange, yellow.
			nb = 0
			for (i = 1; i <= nk; i++) {
				for (j = 1; j <= nb; j++) if (bl[j] == kl[i]) break
				if (j > nb) { nb++; bl[nb] = kl[i]; bt[nb] = kt[i]; bf[nb] = fo[keys[i]]; be[nb] = fe[keys[i]]; bz[nb] = fe[keys[i]] }
				else {
					bt[j] = bt[j] "," kt[i]
					if (fe[keys[i]] > bz[j]) bz[j] = fe[keys[i]]
				}
			}
			shown = (nb > 2) ? 2 : nb
			printf "WARN_N=%d\n", shown
			for (i = 1; i <= shown; i++)
				printf "WARN%d_LEVEL=%d\nWARN%d_TYPE=\"%s\"\nWARN%d_FROM=%d\nWARN%d_UNTIL=%d\nWARN%d_END=%d\n", i, bl[i], i, bt[i], i, bf[i], i, be[i], i, bz[i]
			ne = (nk > 8) ? 8 : nk
			printf "WARNE_N=%d\n", ne
			for (i = 1; i <= ne; i++)
				printf "WARNE%d=\"%d %s %d %d\"\n", i, kl[i], kt[i], fo[keys[i]], fe[keys[i]]
			printf "WARN_LOG=\"%d entries, %d for this area, %d kinds, areas like: %s\"\n", n, m, nk, sample
		}')
	# WARN_AT: when these warnings were fetched (the screen notes warnings over 2 h old). Not part
	# of the screen signature (screen_sig).
	echo "$res
WARN_AT=$(date +%s)" >"$WARN_ENV.tmp" && mv "$WARN_ENV.tmp" "$WARN_ENV"
	# The bubble drawn ahead (warn_prepare) shows the old codes: the next drawing makes a new one.
	rm -f "$STATE/warnpop.band"
	eval "$res"
	log "warn: via $via, area=$key, $WARN_LOG; shown $WARN_N: ${WARN1_LEVEL:-} ${WARN1_TYPE:-} ${WARN2_LEVEL:-} ${WARN2_TYPE:-} în $(($(date +%s) - wt0)) s"
	return 0
}

# Round a decimal to the nearest integer (handles negatives).
# Never "-0": a small negative value (-0.3) shows as 0.
round() {
	awk -v v="$1" 'BEGIN { x = sprintf("%.0f", v); if (x == "-0") x = "0"; printf "%s", x }'
}

# WMO weather code -> icon name (day/night aware) and short description.
# Forecast weekday abbreviation: fetched in Romanian, shown in the UI language.
wd_name() {
	[ "$UI_LANG" = en ] || { echo "$1"; return; }
	case $1 in
	Dum) echo Sun ;;
	Lun) echo Mon ;;
	Mar) echo Tue ;;
	Mie) echo Wed ;;
	Joi) echo Thu ;;
	Vin) echo Fri ;;
	*) echo Sat ;;
	esac
}

# Romanian date line, e.g. "Sâmbătă, 24 octombrie" (the Kindle has no locale data).
ro_date() {
	if [ "$UI_LANG" = en ]; then
		set -- $(date '+%d')
		echo "$(date '+%A, %B') ${1#0}"
		return
	fi
	set -- $(date '+%w %d %m')
	case $1 in
	0) rd_wd="Duminică" ;;
	1) rd_wd="Luni" ;;
	2) rd_wd="Marți" ;;
	3) rd_wd="Miercuri" ;;
	4) rd_wd="Joi" ;;
	5) rd_wd="Vineri" ;;
	*) rd_wd="Sâmbătă" ;;
	esac
	rd_d=${2#0}
	case ${3#0} in
	1) rd_mo=ianuarie ;;
	2) rd_mo=februarie ;;
	3) rd_mo=martie ;;
	4) rd_mo=aprilie ;;
	5) rd_mo=mai ;;
	6) rd_mo=iunie ;;
	7) rd_mo=iulie ;;
	8) rd_mo=august ;;
	9) rd_mo=septembrie ;;
	10) rd_mo=octombrie ;;
	11) rd_mo=noiembrie ;;
	*) rd_mo=decembrie ;;
	esac
	echo "$rd_wd, $rd_d $rd_mo"
}

# describe CODE IS_DAY [GUST_KMH]: sets ICON, DESC and WET_NOW for a WMO weather code.
# Icons (v2.069): clear/partly have a -day/-night version; 65 and 82 = heavy-rain, 66-69 =
# sleet, 96/99 = hail. A dry code (0-3, 45, 48) with gusts of WIND_GUST km/h or more (50 by
# default) shows the wind icon and "Vânt puternic". Without GUST (the next days) no wind icon.
describe() {
	code=$1
	day=$2
	sfx=night
	[ "$day" = 1 ] && sfx=day
	case $code in
	0) ICON=clear-$sfx; DESC="Senin" ;;
	1) ICON=partly-$sfx; DESC="Aproape senin" ;;
	2) ICON=partly-$sfx; DESC="Parțial noros" ;;
	3) ICON=cloudy; DESC="Înnorat" ;;
	45 | 48) ICON=fog; DESC="Ceață" ;;
	51 | 53 | 55) ICON=drizzle; DESC="Burniță" ;;
	56 | 57) ICON=drizzle; DESC="Burniță înghețată" ;;
	61) ICON=rain; DESC="Ploaie slabă" ;;
	63) ICON=rain; DESC="Ploaie" ;;
	65) ICON=heavy-rain; DESC="Ploaie intensă" ;;
	66 | 67) ICON=sleet; DESC="Ploaie înghețată" ;;
	68 | 69) ICON=sleet; DESC="Lapoviță" ;; # only from MET Norway (sleet)
	71) ICON=snow; DESC="Ninsoare slabă" ;;
	73) ICON=snow; DESC="Ninsoare" ;;
	75) ICON=snow; DESC="Ninsoare intensă" ;;
	77) ICON=snow; DESC="Zăpadă fină" ;;
	80) ICON=rain; DESC="Averse slabe" ;;
	81) ICON=rain; DESC="Averse" ;;
	82) ICON=heavy-rain; DESC="Averse intense" ;;
	85 | 86) ICON=snow; DESC="Averse de ninsoare" ;;
	95) ICON=thunder; DESC="Furtună" ;;
	96 | 99) ICON=hail; DESC="Furtună cu grindină" ;;
	*) ICON=cloudy; DESC="Cod $code" ;;
	esac
	ds_wind=0
	case $code in
	0 | 1 | 2 | 3 | 45 | 48)
		case $3 in
		"" | null | -) ;;
		*) [ "$(awk -v g="$3" -v p="${WIND_GUST:-50}" 'BEGIN { print (g + 0 >= p + 0) ? 1 : 0 }')" = 1 ] &&
			ds_wind=1 ICON=wind DESC="Vânt puternic" ;;
		esac
		;;
	esac
	if [ "$UI_LANG" = en ]; then
		case $code in
		0) DESC="Clear" ;;
		1) DESC="Mostly clear" ;;
		2) DESC="Partly cloudy" ;;
		3) DESC="Overcast" ;;
		45 | 48) DESC="Fog" ;;
		51 | 53 | 55) DESC="Drizzle" ;;
		56 | 57) DESC="Freezing drizzle" ;;
		61) DESC="Light rain" ;;
		63) DESC="Rain" ;;
		65) DESC="Heavy rain" ;;
		66 | 67) DESC="Freezing rain" ;;
		68 | 69) DESC="Sleet" ;;
		71) DESC="Light snow" ;;
		73) DESC="Snow" ;;
		75) DESC="Heavy snow" ;;
		77) DESC="Snow grains" ;;
		80) DESC="Light showers" ;;
		81) DESC="Showers" ;;
		82) DESC="Heavy showers" ;;
		85 | 86) DESC="Snow showers" ;;
		95) DESC="Thunderstorm" ;;
		96 | 99) DESC="Thunderstorm, hail" ;;
		*) DESC="Code $code" ;;
		esac
		[ "$ds_wind" = 1 ] && DESC="Strong wind"
	fi
	case $code in
	71 | 73 | 75 | 77 | 85 | 86) WET_NOW="Snowing now" ;;
	5? | 6? | 8? | 9?) WET_NOW="Raining now" ;;
	*) WET_NOW="" ;;
	esac
}


# Warning types in capitals for the warning box (MeteoAlarm's English words, comma separated).
warn_type_up() {
	wu_out=""
	for w in $(echo "$1" | tr ',' ' '); do
		if [ "$UI_LANG" = en ]; then
			wu_w=$(echo "$w" | tr '-' ' ' | tr 'a-z' 'A-Z')
		else
			case $w in
			wind) wu_w=VÂNT ;;
			snow-ice | snow/ice) wu_w="NINSOARE, POLEI" ;;
			thunderstorm*) wu_w=FURTUNI ;;
			fog) wu_w=CEAȚĂ ;;
			high-temperature*) wu_w=CANICULĂ ;;
			low-temperature*) wu_w=GER ;;
			coastal*) wu_w="FENOMENE COSTIERE" ;;
			forest-fire*) wu_w="RISC DE INCENDIU" ;;
			avalanche*) wu_w=AVALANȘE ;;
			rain-flood*) wu_w="PLOI, INUNDAȚII" ;;
			rain*) wu_w=PLOI ;;
			flood*) wu_w=INUNDAȚII ;;
			*) wu_w=$(echo "$w" | tr 'a-z' 'A-Z') ;;
			esac
		fi
		wu_out="${wu_out:+$wu_out, }$wu_w"
	done
	echo "$wu_out"
}

# Weekday and time of an epoch time, e.g. "Lun 09:40" ("Mon 09:40").
warn_day() {
	set -- "$(date -d "@$1" '+%u %H:%M' 2>/dev/null)"
	if [ "$UI_LANG" = en ]; then set -- "${1#* }" Mon Tue Wed Thu Fri Sat Sun ${1%% *}
	else set -- "${1#* }" Lun Mar Mie Joi Vin Sâm Dum ${1%% *}; fi
	eval "echo \"\${$(( ${9} + 1 ))} \$1\""
}

# Weekday in capitals for the day headers ("MIE", "WED").
# Capitals, Romanian letters included (tr alone does not know them).
upper() {
	echo "$1" | sed 's/ă/Ă/g; s/â/Â/g; s/î/Î/g; s/ș/Ș/g; s/ş/Ş/g; s/ț/Ț/g; s/ţ/Ţ/g' | tr 'a-z' 'A-Z'
}

wd_upper() {
	case $(wd_name "$1") in
	Dum) echo DUM ;; Lun) echo LUN ;; Mar) echo MAR ;; Mie) echo MIE ;; Joi) echo JOI ;;
	Vin) echo VIN ;; Sâm) echo SÂM ;;
	*) wd_name "$1" | tr 'a-z' 'A-Z' ;;
	esac
}

# County of the chosen place, from cities.txt (empty if it is not listed).
place_county() {
	awk -F'|' -v t="$PLACE" '$1 != "*" && $2 == t { print $1; exit }' "$CITIES" 2>/dev/null
}

# Licence plate code of a Romanian county ("Călărași" -> CL).
county_code() {
	case $1 in
	Alba) echo AB ;; Arad) echo AR ;; Argeș) echo AG ;; Bacău) echo BC ;; Bihor) echo BH ;;
	Bistrița-Năsăud) echo BN ;; Botoșani) echo BT ;; Brașov) echo BV ;; Brăila) echo BR ;;
	București) echo B ;; Buzău) echo BZ ;; Caraș-Severin) echo CS ;; Cluj) echo CJ ;;
	Constanța) echo CT ;; Covasna) echo CV ;; Călărași) echo CL ;; Dolj) echo DJ ;;
	Dâmbovița) echo DB ;; Galați) echo GL ;; Giurgiu) echo GR ;; Gorj) echo GJ ;;
	Harghita) echo HR ;; Hunedoara) echo HD ;; Ialomița) echo IL ;; Iași) echo IS ;;
	Ilfov) echo IF ;; Maramureș) echo MM ;; Mehedinți) echo MH ;; Mureș) echo MS ;;
	Neamț) echo NT ;; Olt) echo OT ;; Prahova) echo PH ;; "Satu Mare") echo SM ;;
	Sibiu) echo SB ;; Suceava) echo SV ;; Sălaj) echo SJ ;; Teleorman) echo TR ;;
	Timiș) echo TM ;; Tulcea) echo TL ;; Vaslui) echo VS ;; Vrancea) echo VN ;; Vâlcea) echo VL ;;
	esac
}

# "Călărași, CL": the place with its county code.
city_label() {
	cl_c=$(county_code "$(place_county)")
	echo "$PLACE${cl_c:+, $cl_c}"
}

# Word N (from 1) of a space separated list.
nth() {
	nth_i=$1
	set -- $2
	eval "echo \"\${$nth_i}\""
}

# --- Drawing ---------------------------------------------------------------

# The screens are authored at the Paperwhite's own resolution: a 758x1024 canvas in portrait,
# 1024x758 in landscape (ORIENT). layout_init scales it uniformly to the real screen and centers
# it, so the same numbers work on other Kindles. The city picker keeps the older 600x800 canvas
# (layout_init small, no longer used). Every helper below takes canvas coordinates.
# REKINDLE_VIEW=WxH overrides the target size (testing other sizes on one device).
layout_init() {
	CW=758 CH=1024
	[ "$ORIENT" = landscape ] && CW=1024 CH=758
	if [ "$1" = small ]; then
		CW=600 CH=800
		[ "$ORIENT" = landscape ] && CW=800 CH=600
	fi
	eval "$(fbink -e | tr ';' '\n' | grep -e '^viewWidth=' -e '^viewHeight=')"
	SCR_W=${viewWidth:-600}
	SCR_H=${viewHeight:-800}
	tw=$SCR_W th=$SCR_H
	if [ -n "$REKINDLE_VIEW" ]; then
		tw=${REKINDLE_VIEW%x*} th=${REKINDLE_VIEW#*x}
	fi
	# Scale in thousandths: the smaller of the two axis ratios, so nothing overflows.
	S=$((tw * 1000 / CW))
	[ $((th * 1000 / CH)) -lt "$S" ] && S=$((th * 1000 / CH))
	OX=$(((SCR_W - CW * S / 1000) / 2))
	OY=$(((SCR_H - CH * S / 1000) / 2))
	set_bands
}

# Canvas -> device: positions (offset + scale) and lengths (scale, at least 1 px).
px_x() { echo $((OX + $1 * S / 1000)); }
px_y() { echo $((OY + $1 * S / 1000)); }
px_len() {
	v=$(($1 * S / 1000))
	[ "$v" -lt 1 ] && v=1
	echo "$v"
}

# Text helpers: nothing is refreshed (-b); `--` lets text start with "-" (negative temperatures).
# Font sizes are FBInk px: the height of the line (ascent + descent), about 1.12 x the em size.
# fb_text FONT PX TOP LEFT RIGHT TEXT [extra fbink flags...]: centered in the [LEFT, CW-RIGHT] band.
fb_text() {
	font=$1 px=$(px_len "$2") top=$(px_y "$3") left=$(px_x "$4") text=$6
	right=$((SCR_W - $(px_x $((CW - $5)))))
	shift 6
	fbink -q -b -m "$@" -t regular="$font",px="$px",top="$top",left="$left",right="$right" -- "$text" >/dev/null 2>&1
}

# fb_ltext FONT PX TOP LEFT TEXT [extra fbink flags...]: left edge at LEFT.
fb_ltext() {
	font=$1 px=$(px_len "$2") top=$(px_y "$3") left=$(px_x "$4") text=$5
	shift 5
	fbink -q -b "$@" -t regular="$font",px="$px",top="$top",left="$left" -- "$text" >/dev/null 2>&1
}

# fb_rtext FONT PX TOP RIGHT_EDGE TEXT [extra fbink flags...]: right edge at RIGHT_EDGE.
# Sets RTEXT_LEFT to the text's left edge (canvas units) for placing things before it.
fb_rtext() {
	rfont=$1 rpx=$(px_len "$2") rtop=$(px_y "$3") rtext=$5
	w=$(text_width "$rfont" "$rpx" "$rtext")
	rx=$(($(px_x "$4") - ${w:-0}))
	RTEXT_LEFT=$(((rx - OX) * 1000 / S))
	shift 5
	fbink -q -b "$@" -t regular="$rfont",px="$rpx",top="$rtop",left="$rx" -- "$rtext" >/dev/null 2>&1
}

# fb_ctext FONT PX TOP CENTER_X TEXT [extra fbink flags...]: centered on CENTER_X.
fb_ctext() {
	c_f=$1 c_p=$2 c_t=$3 c_s=$5
	c_w=$(tw_c "$c_f" "$c_p" "$c_s")
	c_x=$(($4 - c_w / 2))
	shift 5
	fb_ltext "$c_f" "$c_p" "$c_t" "$c_x" "$c_s" "$@"
}

fb_rect() {
	# fb_rect TOP LEFT WIDTH HEIGHT COLOR
	fbink -q -b -B "$5" -k top="$(px_y "$1")",left="$(px_x "$2")",width="$(px_len "$3")",height="$(px_len "$4")" >/dev/null 2>&1
}

# fb_frame TOP LEFT WIDTH HEIGHT: white box with a 2 px black outline.
fb_frame() {
	fb_rect "$1" "$2" "$3" "$4" BLACK
	fb_rect $(($1 + 2)) $(($2 + 2)) $(($3 - 4)) $(($4 - 4)) WHITE
}

# fb_band TOP LEFT WIDTH HEIGHT: light gray label band with a 2 px black outline (black text
# goes on top; white text did not show on the Kindle's FBInk).
fb_band() {
	fb_rect "$1" "$2" "$3" "$4" BLACK
	fb_rect $(($1 + 2)) $(($2 + 2)) $(($3 - 4)) $(($4 - 4)) GRAYD
}

# fb_pill TOP LEFT WIDTH HEIGHT [WHITE|GRAYA]: like fb_band, with rounded ends (ui/cod-st.png
# and cod-dr.png, 12 px wide, made for HEIGHT 42) as on the other boxes; light gray, or white,
# or medium gray (cod-st-gri.png).
fb_pill() {
	case $5 in WHITE) pl_c=-alb ;; GRAYA) pl_c=-gri ;; *) pl_c="" ;; esac
	fb_rect "$1" $(($2 + 12)) $(($3 - 24)) "$4" BLACK
	fb_rect $(($1 + 2)) $(($2 + 12)) $(($3 - 24)) $(($4 - 4)) "${5:-GRAYD}"
	fb_image "$DIR/ui/cod-st$pl_c.png" "$2" "$1" 12 "$4"
	fb_image "$DIR/ui/cod-dr$pl_c.png" $(($2 + $3 - 12)) "$1" 12 "$4"
}

# fb_refresh TOP LEFT WIDTH HEIGHT: refresh only this rectangle of the screen (non-flashing).
fb_refresh() {
	fbink -q -s top="$(px_y "$1")",left="$(px_x "$2")",width="$(px_len "$3")",height="$(px_len "$4")" >/dev/null 2>&1
}

# fb_image FILE X Y W H: draw an image scaled to W x H canvas px.
fb_image() {
	fbink -q -b -g file="$1",x="$(px_x "$2")",y="$(px_y "$3")",w="$(px_len "$4")",h="$(px_len "$5")" >/dev/null 2>&1
}

# Width in device px of TEXT at device PX in FONT, from the font's width table. FBInk scales a
# font by PX / (ascent + descent) = PX / 2288 units. Measuring with FBInk itself drew stray
# glyphs at the top left of the screen on the Kindle, so it is not used. UTF-8 is matched
# byte-wise: 3-, 2-, then 1-byte sequences. Unknown characters count as 1100 units.
text_width() {
	awk -v f="${1%.ttf}.wid" -v px="$2" -v s="$3" 'BEGIN {
		while ((getline l < f) > 0) { sp = index(l, " "); w[substr(l, sp + 1)] = substr(l, 1, sp - 1) + 0 }
		n = length(s); t = 0
		for (i = 1; i <= n; ) {
			c = substr(s, i, 3)
			if (c in w) { t += w[c]; i += 3; continue }
			c = substr(s, i, 2)
			if (c in w) { t += w[c]; i += 2; continue }
			c = substr(s, i, 1)
			t += (c in w) ? w[c] : 1100
			i++
		}
		printf "%d\n", t * px / 2288 + 0.5
	}'
}

# Width of TEXT in canvas units: tw_c FONT PX TEXT.
tw_c() {
	t_w=$(text_width "$1" "$(px_len "$2")" "$3")
	echo $((${t_w:-0} * 1000 / S))
}

# fit_px FONT PX MAXW TEXT: the largest size up to PX at which TEXT fits in MAXW canvas px.
fit_px() {
	f_p=$2
	while [ "$f_p" -gt 14 ] && [ "$(tw_c "$1" "$f_p" "$4")" -gt "$3" ]; do
		f_p=$((f_p * 92 / 100))
	done
	echo "$f_p"
}

# fb_head TOP HEIGHT CENTER_X MAXW TEXT [PX]: box title in the gray header band at TOP (HEIGHT
# incl. the outline). Capitals at about half the band's height (or at PX), shrunk to fit MAXW;
# drawn twice, 1 px apart, so it reads heavier than plain bold from a distance.
fb_head() {
	h_p=$(fit_px "$F_BOLD" "${6:-$((($2 - 4) * 76 / 100))}" $(($4 - 1)) "$5")
	h_x=$(($3 - $(tw_c "$F_BOLD" "$h_p" "$5") / 2))
	h_t=$(($1 + $2 / 2 - h_p * 485 / 1000))
	fb_ltext "$F_BOLD" "$h_p" "$h_t" "$h_x" "$5" -O
	fb_ltext "$F_BOLD" "$h_p" "$h_t" $((h_x + 1)) "$5" -O
}

# Static parts of a screen (frames, black headers, buttons): one image from ui/.
draw_chrome() {
	fb_image "$DIR/ui/$1.png" 0 0 "$CW" "$CH"
}

# Weather icon by name: icon IMAGE_LEFT IMAGE_TOP SIZE.
draw_icon() {
	fb_image "$DIR/icons/$ICON.png" "$1" "$2" "$3" "$3"
}

# The current icon with the middle of its drawing (not of the file) at CX CY, as large as
# fits: at most SIZE, the drawing at most HALF_H above and below CY and MAXW wide.
# draw_icon_c CX CY SIZE HALF_H MAXW (IC_LEFT / IC_RIGHT: edges the image must not pass,
# IC_PCT: final size in percent)
draw_icon_c() {
	set -- "$@" $(grep "^$ICON " "$DIR/icons/centru.txt" | cut -d' ' -f2-)
	[ -n "$9" ] || set -- "$1" "$2" "$3" "$4" "$5" 0 0 200 200
	ic_s=$3
	ic_h=$((${9} - $7)) ic_w=$(($8 - $6))
	[ $((ic_s * ic_h / 200)) -gt $(($4 * 2)) ] && ic_s=$(($4 * 2 * 200 / ic_h))
	[ $((ic_s * ic_w / 200)) -gt "$5" ] && ic_s=$(($5 * 200 / ic_w))
	ic_s=$((ic_s * ${IC_PCT:-100} / 100))
	# IC_FIT=1: when the square would start above IC_TOP it moves down to it, and shrinks
	# only if the drawing would then pass IC_BOT (the texts under it).
	if [ "${IC_FIT:-0}" = 1 ] && [ $(($2 - ic_s * ($7 + ${9}) / 400)) -lt "${IC_TOP:-0}" ] &&
		[ $((IC_TOP + ic_s * ${9} / 200)) -gt "$IC_BOT" ]; then
		ic_s=$(((IC_BOT - IC_TOP) * 200 / ${9}))
	fi
	ic_x=$(($1 - ic_s * ($6 + $8) / 400))
	# The file has a white background: keep it off the temperature (IC_LEFT) and inside the
	# box it sits in (IC_RIGHT).
	[ "$ic_x" -lt "${IC_LEFT:-0}" ] && ic_x=$IC_LEFT
	[ $((ic_x + ic_s)) -gt "$IC_RIGHT" ] && ic_x=$((IC_RIGHT - ic_s))
	# Nor over a line above it (IC_TOP: the first free row).
	ic_y=$(($2 - ic_s * ($7 + ${9}) / 400))
	[ "$ic_y" -lt "${IC_TOP:-0}" ] && ic_y=$IC_TOP
	draw_icon "$ic_x" "$ic_y" "$ic_s"
}

# Current temperature: a short thin minus (a bar, not the "-" glyph) centred on the height of
# the digits, the number, a small "°" level with its top and the unit ("C" or "F") on its
# baseline. temp_size PX MAXW shrinks PX until it fits MAXW and sets t_p, t_neg, t_n (digits
# only), t_mw (minus bar + gap), t_wn, t_gap, t_wu, t_u and T_W (the whole width).
temp_size() {
	t_n=$(tconv "$W_TEMP")
	t_neg=0
	case $t_n in -*) t_neg=1 t_n=${t_n#-} ;; esac
	t_p=$1
	while :; do
		t_u=$((t_p * ${T_UR:-43} / 100))
		t_wn=$(tw_c "$F_BOLD" "$t_p" "$t_n")
		if [ "${T_UTOP:-0}" = 1 ]; then t_wu=$(tw_c "$F_BOLD" "$t_u" "°$UNIT_T")
		else t_wu=$(tw_c "$F_BOLD" "$t_u" "$UNIT_T"); fi
		t_gap=$((t_p / 25))
		# Minus: 30% of the digit height long, 7.5% thick, 12% from the digits (mock-ups).
		t_mw=0
		[ "$t_neg" = 1 ] && t_mw=$((t_p * 64 * 42 / 10000))
		T_W=$((t_mw + t_wn + t_gap + t_wu))
		[ "$T_W" -le "$2" ] || [ "$t_p" -lt 60 ] && break
		t_p=$((t_p * 94 / 100))
	done
}

# draw_temp LEFT BASELINE PX MAXW. Sets TEMP_END (canvas x where the unit ends).
draw_temp() {
	temp_size "$3" "$4"
	draw_temp_at "$1" "$2"
}

# draw_temp_at LEFT BASELINE: draw what temp_size measured.
draw_temp_at() {
	# FBInk px: ascent 0.81, digit height 0.64 of the size (Liberation Sans).
	t_dh=$((t_p * 64 / 100))
	t_x=$1
	if [ "$t_neg" = 1 ]; then
		t_mt=$((t_dh * 75 / 1000))
		[ "$t_mt" -lt 4 ] && t_mt=4
		fb_rect $(($2 - t_dh / 2 - t_mt / 2)) "$t_x" $((t_dh * 30 / 100)) "$t_mt" BLACK
		t_x=$((t_x + t_mw))
	fi
	fb_ltext "$F_BOLD" "$t_p" $(($2 - t_p * 81 / 100)) "$t_x" "$t_n" -O
	t_x=$((t_x + t_wn + t_gap))
	if [ "${T_UTOP:-0}" = 1 ]; then
		# "°C" in one piece, its top level with the top of the digits (portrait, v2.069).
		fb_ltext "$F_BOLD" "$t_u" $(($2 - t_dh - t_u * 17 / 100)) "$t_x" "°$UNIT_T" -O
	else
		fb_ltext "$F_BOLD" "$t_u" $(($2 - t_dh - t_u * 17 / 100)) "$t_x" "°" -O
		fb_ltext "$F_BOLD" "$t_u" $(($2 - t_u * 81 / 100)) "$t_x" "$UNIT_T" -O
	fi
	TEMP_END=$((t_x + t_wu))
}

# No warning codes: the free area TOP..BOTTOM is split in two equal halves, the weather icon
# centred in the upper one and the temperature in the lower one, both on CX (mock-ups of
# 28 Oct). ICON_PCT / DIGIT_PCT: drawing and digit height as a share of a half.
# draw_now_split CX TOP BOTTOM MAXW ICON_PCT DIGIT_PCT [ICON_MAXW]
draw_now_split() {
	ns_half=$((($3 - $2) / 2))
	ns_ic=$(($2 + ns_half / 2)) ns_tc=$(($2 + ns_half + ns_half / 2))
	# The icon file (white square) is at most a half high, so a wide flat drawing such as
	# "cloudy" does not grow over the clock or the digits; drawn first, the digits go on top.
	ns_ih=$((ns_half * $5 / 100))
	IC_LEFT=0 IC_RIGHT=1024 IC_PCT=100 IC_TOP=$(($2 + 2))
	draw_icon_c "$1" "$ns_ic" "$ns_half" $((ns_ih / 2)) "${7:-$4}"
	IC_TOP=0
	# Digit height = DIGIT_PCT of the half (digit height is 0.64 of the FBInk px).
	temp_size $((ns_half * $6 * 100 / 6400)) "$4"
	t_dh=$((t_p * 64 / 100))
	draw_temp_at $(($1 - T_W / 2)) $((ns_tc + t_dh / 2))
}

# Portrait without codes: the free area LEFT..RIGHT x TOP..BOTTOM split in two equal halves
# side by side, the temperature in the left one, right-aligned on the middle (the room on its
# left takes the minus in winter), and the icon centred in the right one, both on the middle row
# of the area (mock-ups of 29 Oct). draw_now_side LEFT TOP RIGHT BOTTOM
draw_now_side() {
	nd_mid=$((($1 + $3) / 2)) nd_cy=$((($2 + $4) / 2)) nd_hw=$((($3 - $1) / 2))
	IC_LEFT=$((nd_mid + 2)) IC_RIGHT=$3 IC_PCT=100 IC_TOP=$(($2 + 2))
	draw_icon_c $((nd_mid + nd_hw / 2)) "$nd_cy" 300 $((($4 - $2) / 2 - 20)) $((nd_hw - 30))
	IC_TOP=0
	# Same size as "12°C" in the mock-ups; a longer one ("-12°C") shrinks to the half.
	temp_size 252 $((nd_hw - 12))
	t_dh=$((t_p * 64 / 100))
	# +2: the unit's right side bearing, so the "C" itself ends on the middle.
	draw_temp_at $((nd_mid + 2 - T_W)) $((nd_cy + t_dh / 2))
}

# With warning codes: the free area LEFT..RIGHT x TOP..BOTTOM split in two equal halves side
# by side, the temperature centred (both ways) in the left one and the icon centred in the
# right one (v2.067). draw_now_pair LEFT TOP RIGHT BOTTOM PX
draw_now_pair() {
	np_mid=$((($1 + $3) / 2)) np_cy=$((($2 + $4) / 2)) np_hw=$((($3 - $1) / 2)) np_h=$(($4 - $2))
	IC_LEFT=$((np_mid + 4)) IC_RIGHT=$(($3 + 8)) IC_PCT=97 IC_TOP=$(($2 + 2))
	draw_icon_c $((np_mid + np_hw / 2)) "$np_cy" 200 $((np_h / 2 - 6)) $((np_hw - 12))
	IC_TOP=0
	# The digits no higher than the area minus room for the "°" above them.
	np_p=$5
	[ $((np_p * 64 / 100)) -gt $((np_h * 80 / 100)) ] && np_p=$((np_h * 80 * 100 / 6400))
	temp_size "$np_p" $((np_hw - 6))
	t_dh=$((t_p * 64 / 100))
	draw_temp_at $(($1 + (np_hw - T_W) / 2)) $((np_cy + t_dh / 2))
}

# Weekday and date, right-aligned under the clock.
draw_date() {
	fb_rtext "$F_REG" "${DATE_PX:-26}" "$DATE_Y" "$DATE_R" "$(ro_date)"
}

draw_clock() {
	if [ "$CLK12" = 1 ]; then
		ck=$(date '+%I:%M')
		ck_pm=$(date '+%p')
		ck_w=$(tw_c "$F_BOLD" 22 "$ck_pm")
		fb_rtext "$F_BOLD" "$CLK_PX" "$CLOCK_TOP" $((CLK_R - ck_w - 4)) "${ck#0}" -O
		fb_ltext "$F_BOLD" 22 $((CLOCK_TOP + CLK_PX * 81 / 100 - 18)) $((CLK_R - ck_w)) "$ck_pm" -O
	else
		fb_rtext "$F_BOLD" "$CLK_PX" "$CLOCK_TOP" "$CLK_R" "$(date '+%H:%M')" -O
	fi
}

# Amount for the boxes: "2,4 mm" (Romanian decimal comma), "0 mm" when none, "–" when the
# forecast was saved by an older version (no W_AMTS). mm_text VALUE
mm_text() {
	case $1 in
	"" | -) echo "–" ;;
	0.0 | 0) echo "0 mm" ;;
	*) if [ "$UI_LANG" = ro ]; then echo "$1 mm" | tr . ,; else echo "$1 mm"; fi ;;
	esac
}

# Day N of the forecast (1 = tomorrow): sets D_WD D_DATE D_HI D_LO D_POP and ICON DESC.
day_data() {
	D_WD=$(nth "$1" "$W_D_DAYS")
	D_DATE=$(nth "$1" "$W_D_DATES")
	D_HI=$(tconv "$(nth "$1" "$W_D_MAX")")
	D_LO=$(tconv "$(nth "$1" "$W_D_MIN")")
	D_POP=$(nth "$1" "$W_D_POP")
	describe "$(nth "$1" "$W_D_CODES")" 1 "$(nth "$1" "$W_D_GUST")"
}

# Portrait card for tomorrow / the day after: title, icon, big high, gray "/ low", description.
# draw_day_card LEFT DAY TITLE
draw_day_card() {
	day_data "$2"
	[ -n "$D_WD" ] || return 0
	dc=$(($1 + 165))
	fb_head 574 52 "$dc" 290 "$3"
	dh="$D_HI°" dlo="/ $D_LO°"
	# High at 93 px, low at half that; both shrink together when "-8° / -15°" would not fit.
	dhp=93
	while :; do
		dlp=$((dhp / 2))
		dwh=$(tw_c "$F_BOLD" "$dhp" "$dh")
		dwl=$(tw_c "$F_REG" "$dlp" "$dlo")
		[ $((84 + dwh + 4 + dwl)) -le 311 ] || [ "$dhp" -lt 50 ] && break
		dhp=$((dhp * 94 / 100))
	done
	dgx=$(($1 + (331 - 84 - dwh - 4 - dwl) / 2))
	[ "$dgx" -lt $(($1 + 8)) ] && dgx=$(($1 + 8))
	draw_icon $((dgx - 10)) 641 92
	# Same baseline as at full size (ascent 0.81 of the size).
	fb_ltext "$F_BOLD" "$dhp" $((625 + (93 - dhp) * 81 / 100)) $((dgx + 84)) "$dh" -O
	fb_ltext "$F_REG" "$dlp" $((664 + (47 - dlp) * 81 / 100)) $((dgx + 84 + dwh + 4)) "$dlo" -O -C GRAY5
	fb_ctext "$F_REG" 30 734 "$dc" "$DESC" -O
}

# Columns of a day box: draw_day_cols FIRST_DAY LEFT COL_WIDTH HEAD_TOP ICON_TOP ICON TEMP_TOP TEMP_PX
# HEAD_HEIGHT
draw_day_cols() {
	dk=0
	while [ "$dk" -lt 3 ]; do
		day_data $(($1 + dk))
		[ -n "$D_WD" ] || break
		dcx=$(($2 + dk * $3 + $3 / 2))
		fb_head "$4" "$9" "$dcx" $(($3 - 40)) "$(wd_upper "$D_WD")"
		draw_icon $((dcx - $6 / 2)) "$5" "$6"
		dtp=$(fit_px "$F_BOLD" "$8" $(($3 - 26)) "$D_HI° / $D_LO°")
		fb_ctext "$F_BOLD" "$dtp" $(($7 + ($8 - dtp) * 6 / 10)) "$dcx" "$D_HI° / $D_LO°" -O
		dk=$((dk + 1))
	done
}

# Precipitation in groups of 3 hours (2.068, in place of the 12 hourly boxes): one line per
# group with a wet hour (W_WET), at most three, the nearest first:
# "FROM TO MAX_PROB MM WET_FROM WET_TO SNOW" (hours as HH:00, MM "-" when unknown, SNOW 1 when
# most wet hours of the group are snowy).
rain_groups() {
	echo "$W_HOURS|$W_PROBS|$W_WET|$W_SNOWY|${W_AMTS:--}" | awk -F'|' '
		function hh(h) { h = h % 24; return (h < 10 ? "0" h : h) ":00" }
		{
			n = split($1, H, " "); split($2, P, " "); split($3, W, " "); split($4, S, " ")
			na = split($5, A, " ")
			out = 0
			for (g = 0; g * 3 < n && out < 3; g++) {
				mp = 0; mm = 0; wf = -1; wl = -1; sn = 0; nw = 0
				for (k = g * 3 + 1; k <= g * 3 + 3 && k <= n; k++) {
					if (P[k] + 0 > mp) mp = P[k] + 0
					if (na >= k) mm += A[k]
					if (W[k] == 1) { if (wf < 0) wf = k; wl = k; nw++; if (S[k] == 1) sn++ }
				}
				if (wf < 0) continue
				h0 = substr(H[g * 3 + 1], 1, 2) + 0
				hl = substr(H[(g * 3 + 3 <= n) ? g * 3 + 3 : n], 1, 2) + 1
				mt = (na >= n) ? sprintf("%.1f", mm) : "-"
				wl_ = ""
				for (k = g * 3 + 1; k <= g * 3 + 3 && k <= n; k++) if (W[k] == 1) wl_ = wl_ (wl_ == "" ? "" : ",") substr(H[k], 1, 2)
				print hh(h0), hh(hl), mp, mt, hh(substr(H[wf], 1, 2) + 0), hh(substr(H[wl], 1, 2) + 1), (sn * 2 > nw) ? 1 : 0, wl_
				out++
			}
		}'
}

# Scale of N boxes, the first FILLED black: draw_scale LEFT TOP N FILLED BOX_W
draw_scale() {
	sk=0
	while [ "$sk" -lt "$3" ]; do
		sx=$(($1 + sk * ($5 + 4)))
		fb_rect "$2" "$sx" "$5" 10 BLACK
		[ "$sk" -ge "$4" ] && fb_rect $(($2 + 2)) $((sx + 2)) $(($5 - 4)) 6 WHITE
		sk=$((sk + 1))
	done
}

# Time of day in the chosen clock format ("07:42" or "7:42 AM").
clock_fmt() {
	if [ "$CLK12" = 1 ] && [ -n "$1" ]; then
		echo "$1" | awk -F: '{ h = $1 + 0; s = (h < 12) ? "AM" : "PM"; h = h % 12; if (h == 0) h = 12; printf "%d:%s %s", h, $2, s }'
	else
		echo "${1:-–}"
	fi
}

# Moonrise and moonset today (HH:MM, empty when there is none today) in M_RISE / M_SET,
# computed here (Open-Meteo has no moon data) once a day and kept in $STATE/moon.env. The
# Moon's position from the Astronomical Almanac's low-precision series (about 0.3°), its
# altitude every 10 minutes from local midnight; rise and set where the upper limb, with
# refraction and parallax, crosses the horizon. Within about 3 minutes of PyEphem.
moon_times() {
	M_DAY="" M_RISE="" M_SET=""
	mt_day=$(date +%Y%m%d)
	[ -f "$STATE/moon.env" ] && . "$STATE/moon.env"
	[ "$M_DAY" = "$mt_day" ] && [ "$M_LAT" = "$LATITUDE" ] && [ "$M_LON" = "$LONGITUDE" ] && return 0
	set -- $(date '+%s %H %M %S')
	mt_t0=$(($1 - ${2#0} * 3600 - ${3#0} * 60 - ${4#0}))
	set -- $(awk -v t0="$mt_t0" -v lat="$LATITUDE" -v lon="$LONGITUDE" '
		function rad(d) { return d * 3.14159265358979 / 180 }
		function mod360(x) { x = x - int(x / 360) * 360; return (x < 0) ? x + 360 : x }
		function malt(e,  jd, T, lam, bet, P, eps, l, b, x, y, z, ra, dec, gm, ha, sa) {
			jd = e / 86400 + 2440587.5; T = (jd - 2451545) / 36525
			lam = 218.32 + 481267.881 * T + 6.29 * sin(rad(135.0 + 477198.87 * T)) - 1.27 * sin(rad(259.3 - 413335.36 * T)) \
				+ 0.66 * sin(rad(235.7 + 890534.22 * T)) + 0.21 * sin(rad(269.9 + 954397.74 * T)) \
				- 0.19 * sin(rad(357.5 + 35999.05 * T)) - 0.11 * sin(rad(186.5 + 966404.03 * T))
			bet = 5.13 * sin(rad(93.3 + 483202.02 * T)) + 0.28 * sin(rad(228.2 + 960400.89 * T)) \
				- 0.28 * sin(rad(318.3 + 6003.15 * T)) - 0.17 * sin(rad(217.6 - 407332.21 * T))
			P = 0.9508 + 0.0518 * cos(rad(135.0 + 477198.87 * T)) + 0.0095 * cos(rad(259.3 - 413335.36 * T)) \
				+ 0.0078 * cos(rad(235.7 + 890534.22 * T)) + 0.0028 * cos(rad(269.9 + 954397.74 * T))
			eps = rad(23.439 - 0.013 * T); l = rad(lam); b = rad(bet)
			x = cos(b) * cos(l)
			y = cos(eps) * cos(b) * sin(l) - sin(eps) * sin(b)
			z = sin(eps) * cos(b) * sin(l) + cos(eps) * sin(b)
			ra = atan2(y, x); dec = atan2(z, sqrt(x * x + y * y))
			gm = mod360(280.46061837 + 360.98564736629 * (jd - 2451545))
			ha = rad(gm + lon) - ra
			sa = sin(rad(lat)) * sin(dec) + cos(rad(lat)) * cos(dec) * cos(ha)
			return atan2(sa, sqrt(1 - sa * sa)) * 180 / 3.14159265358979 - (0.7275 * P - 0.5667)
		}
		BEGIN {
			r = 0; s = 0; p = malt(t0)
			for (i = 1; i <= 144; i++) {
				a = malt(t0 + i * 600)
				if (p < 0 && a >= 0 && !r) r = int(t0 + (i - 1 + p / (p - a)) * 600)
				if (p >= 0 && a < 0 && !s) s = int(t0 + (i - 1 + p / (p - a)) * 600)
				p = a
			}
			print r, s
		}')
	[ "${1:-0}" -gt 0 ] && M_RISE=$(date -d "@$1" +%H:%M 2>/dev/null)
	[ "${2:-0}" -gt 0 ] && M_SET=$(date -d "@$2" +%H:%M 2>/dev/null)
	printf 'M_DAY=%s\nM_LAT=%s\nM_LON=%s\nM_RISE=%s\nM_SET=%s\n' "$mt_day" "$LATITUDE" "$LONGITUDE" "$M_RISE" "$M_SET" >"$STATE/moon.env"
	log "moon: rise=${M_RISE:-none} set=${M_SET:-none}"
}

plant_name() {
	if [ "$UI_LANG" = en ]; then
		case $1 in grass) echo grasses ;; *) echo "$1" ;; esac
		return 0
	fi
	case $1 in
	alder) echo arin ;; birch) echo mesteacăn ;; olive) echo măslin ;;
	grass) echo graminee ;; mugwort) echo pelin ;; ragweed) echo ambrozie ;; *) echo "$1" ;;
	esac
}

# Gray dots in the left margin, growing toward the top, over the height of the light swipe
# zone (ui/glisare-p.png, glisare-l.png: 40 px wide).
draw_swipe_dots() {
	[ "${LIGHT_SWIPE:-1}" = 1 ] || return 0
	if [ "$ORIENT" = landscape ]; then sd=l; else sd=p; fi
	fb_image "$DIR/ui/glisare-$sd.png" 0 "$SW_TOP" 40 $((SW_BOT - SW_TOP))
}

# Portrait screen (v2.069, mock-up approved on 2 Dec 2026): header with the buttons, city and
# update time, the temperature (256 px) beside the icon (270 px), the description, one warning
# band, "today at a glance" (precipitation, good hours outside, tonight), then tomorrow wide and
# four more days, the footer. The same in both views (the ☰ menu's "View" changes only the
# landscape screen). Sizes in the comments are those of the mock-up; FBInk px are 1.117 times
# larger (the line height), so a text centred on Y has its top at Y - FBInk px / 2.
draw_portrait() {
	draw_chrome p-nou
	draw_swipe_dots
	draw_clock
	draw_date
	fb_rect 104 40 678 3 BLACK
	if [ -z "$ST_FETCHED" ]; then
		fb_text "$F_BOLD" 40 300 0 0 "$T_LOADING"
		return 0
	fi
	# The icon first: its file is a white square, and the update time goes over its corner.
	ICON=$NOW_ICON
	draw_icon 433 133 270
	cpx=$(fit_px "$F_BOLD" 36 385 "$CITY_LABEL")
	fb_ltext "$F_BOLD" "$cpx" 122 40 "$CITY_LABEL"
	# Temperature: 256 px digits (FBInk 286), centred on y 262, "°C" (64 px) at their top;
	# shrinks in steps when it would reach the icon ("-12°C").
	T_UR=25 T_UTOP=1
	temp_size 286 392
	t_dh=$((t_p * 64 / 100))
	# Centred between the left margin and the icon (v2.069): "4°C" no longer leaves a gap.
	draw_temp_at $((36 + (392 - T_W) / 2)) $((262 + t_dh / 2))
	T_UR=43 T_UTOP=0
	# Description and max / min on the left, feels like and wind on the right.
	pr_w=0
	[ -n "$feels_m" ] && pr_w=$(tw_c "$F_REG" 29 "$feels_m")
	dpx=$(fit_px "$F_BOLD" 40 $((678 - pr_w - 24)) "$NOW_DESC")
	fb_ltext "$F_BOLD" "$dpx" $((418 + (40 - dpx) * 6 / 10)) 40 "$NOW_DESC"
	[ -n "$hilo" ] && fb_ltext "$F_REG" 27 462 40 "$hilo" -C GRAY4
	[ -n "$feels_m" ] && fb_rtext "$F_REG" 29 420 718 "$feels_m"
	[ -n "$wind_m" ] && fb_rtext "$F_REG" 27 462 718 "$wind_m" -C GRAY4
	draw_warn_band
	if [ "$WARN_SHOWN" = 0 ]; then az_y=535; else az_y=566; fi
	draw_glance "$az_y"
	draw_days_p 770
}

# One warning band under the description (v2.069): the first code still on, with "+N" when
# there are more (a tap shows them all). Light gray for yellow, medium gray for orange and red
# (ui/p-avert-1.png, p-avert-2.png: 678 x 56, rounded, 3 px outline), the triangle, the code and
# its type in bold, the period right. Sets WARN_SHOWN and the tap box ($STATE/warnbox).
draw_warn_band() {
	WARN_SHOWN=0
	rm -f "$STATE/warnbox"
	[ "${WARNINGS:-1}" = 1 ] && [ -f "$WARN_ENV" ] || return 0
	WARN_N=0
	. "$WARN_ENV"
	nowe=$(date +%s)
	wk=1 wn=0 wfirst=""
	while [ "$wk" -le "${WARN_N:-0}" ]; do
		eval "wend=\${WARN${wk}_END:-\$WARN${wk}_UNTIL}"
		[ "${wend:-0}" -gt "$nowe" ] && { wn=$((wn + 1)); [ -z "$wfirst" ] && wfirst=$wk; }
		wk=$((wk + 1))
	done
	[ "$wn" -gt 0 ] || return 0
	eval "wlv=\$WARN${wfirst}_LEVEL wty=\$WARN${wfirst}_TYPE wfr=\$WARN${wfirst}_FROM wun=\$WARN${wfirst}_UNTIL"
	set -- $T_WARN
	case $wlv in 1) wname=$1 ;; 2) wname=$2 ;; *) wname=$3 ;; esac
	if [ "$UI_LANG" = en ]; then wlab="$wname $T_WARNCODE"; else wlab="$T_WARNCODE $wname"; fi
	wlab="$wlab · $(warn_type_up "$wty")"
	[ "$wn" -gt 1 ] && wlab="$wlab +$((wn - 1))"
	wper="$(warn_day "$wfr") – $(warn_day "$wun")"
	# Warnings fetched over 2 hours ago (MeteoAlarm not answering): a discreet note.
	wage=$(warn_age_h)
	if [ -n "$wage" ]; then
		if [ "$UI_LANG" = en ]; then wper="$wper · old $wage h"; else wper="$wper · vechi $wage h"; fi
	fi
	wb=1
	[ "$wlv" -ge 2 ] && wb=2
	fb_image "$DIR/ui/p-avert-$wb.png" 40 492 678 56
	fb_image "$DIR/ui/p-triunghi-$wb.png" 56 500 40 40
	wpw=$(tw_c "$F_REG" 25 "$wper")
	wpc=GRAY4
	[ "$wb" = 2 ] && wpc=BLACK
	fb_rtext "$F_REG" 25 $((520 - 12)) 704 "$wper" -O -C "$wpc"
	wlp=$(fit_px "$F_BOLD" 29 $((704 - wpw - 16 - 108)) "$wlab")
	fb_ltext "$F_BOLD" "$wlp" $((520 - wlp / 2)) 108 "$wlab" -O
	echo "$wfirst 40 488 678 64" >"$STATE/warnbox"
	WARN_SHOWN=1
}

# A row of "today at a glance": glance_row TOP ICON LABEL VALUE (50 px high, 40 px icon, label
# 22 px gray, value 28 px bold right, a light line under it).
glance_row() {
	ICON=$2
	draw_icon 54 $(($1 + 5)) 40
	fb_ltext "$F_REG" 25 $(($1 + 25 - 12)) 120 "$3" -C GRAY4
	gr_x=$((120 + $(tw_c "$F_REG" 25 "$3") + 20))
	gr_p=$(fit_px "$F_BOLD" 31 $((710 - gr_x)) "$4")
	fb_rtext "$F_BOLD" "$gr_p" $(($1 + 25 - gr_p / 2)) 710 "$4"
	fb_rect $(($1 + 50)) 40 678 1 GRAYD
}

# "Today at a glance" from TOP: the precipitation due in the window, good hours outside
# (approximate, W_GOOD) and tonight (W_NIGHT: frost, strong gusts, a tropical night or the low).
draw_glance() {
	fb_ltext "$F_BOLD" 22 "$1" 40 "$T_AZI" -C GRAY4
	fb_rect $(($1 + 26)) 40 678 2 BLACK
	gy=$(($1 + 32))
	# Precipitation: "23:00–03:00 · max 80%", "acum–03:00 · …", "de la 23:00 · …" or none.
	if [ "$PREC_SNOW" = 1 ]; then g_i=snow g_l=$T_SNOW; else g_i=rain g_l=$T_RAIN; fi
	if [ -z "$rain_text" ]; then
		g_v=$(printf "$T_NORAIN" "${RAIN_LOOKAHEAD_HOURS:-12}")
	else
		g_s=$W_RAIN_AT
		if [ -n "$WET_NOW" ] || [ "$W_RAIN_AT" = "${W_HOURS%% *}" ]; then g_s=$T_NOW; fi
		if [ -n "$W_RAIN_END" ]; then g_v="$g_s–$W_RAIN_END"
		elif [ "$g_s" = "$T_NOW" ]; then g_v=$T_NOW
		else g_v="$T_RAINFROM $g_s"; g_v=${g_v#"$T_RAIN "}; fi
		[ -n "$W_RAIN_MAXP" ] && [ "$W_RAIN_MAXP" -gt 0 ] 2>/dev/null && g_v="$g_v · max $W_RAIN_MAXP%"
	fi
	glance_row "$gy" "$g_i" "$g_l" "$g_v"
	# Good hours outside, in daylight.
	case $W_GOOD in
	"") g_v="–" ;;
	none) if [ "${W_GOOD_TMR:-0}" = 1 ]; then g_v=$T_NOGOODT; else g_v=$T_NOGOOD; fi ;;
	*) g_v=$W_GOOD; [ "${W_GOOD_TMR:-0}" = 1 ] && g_v="$T_TMR $W_GOOD" ;;
	esac
	glance_row $((gy + 50)) clear-day "$T_GOOD" "$g_v"
	# Tonight: frost first, then strong gusts (WIND_GUST, 50 km/h), a tropical night (20° or
	# more), else the low and its hour.
	g_i=clear-night g_v="–"
	if [ -n "$W_NIGHT" ]; then
		set -- $W_NIGHT
		g_t=$(tconv "$1")
		if awk -v t="$1" 'BEGIN { exit !(t + 0 <= 0) }'; then
			g_i=snow g_v="$T_FROST $g_t° $T_AT $2"
		elif [ "$3" != - ] && [ "$3" -ge "${WIND_GUST:-50}" ] 2>/dev/null; then
			g_i=wind
			if [ "$UNIT_T" = F ]; then g_v="$T_GUSTS $(round "$(awk -v w="$3" 'BEGIN { print w * 0.621371 }')") mph"
			else g_v="$T_GUSTS $3 km/h"; fi
		elif awk -v t="$1" 'BEGIN { exit !(t + 0 >= 20) }'; then
			g_v="$T_WARMN $g_t°"
		else
			g_i=partly-night g_v="$T_NLOW $g_t° $T_AT $2"
		fi
	fi
	glance_row $((gy + 100)) "$g_i" "$T_NIGHT" "$g_v"
}

# The next days from TOP: tomorrow two units wide (icon 84, high 64 px, "min" 26 px), then four
# days one unit each (icon 56, high 40 px, low 26 px), with light lines between them.
draw_days_p() {
	fb_rect "$1" 40 678 2 BLACK
	fb_rect $(($1 + 160)) 40 678 2 BLACK
	dk=1
	while [ "$dk" -le 5 ]; do
		day_data "$dk"
		[ -n "$D_WD" ] || break
		if [ "$dk" = 1 ]; then
			dcx=153
			fb_ctext "$F_BOLD" 29 $(($1 + 24 - 14)) "$dcx" "$T_DAY1"
			draw_icon $((dcx - 62 - 42)) $(($1 + 84 - 42)) 84
			dhp=$(fit_px "$F_BOLD" 71 124 "$D_HI°")
			fb_ctext "$F_BOLD" "$dhp" $(($1 + 82 - dhp / 2)) $((dcx + 44)) "$D_HI°"
			fb_ctext "$F_REG" 29 $(($1 + 140 - 14)) "$dcx" "$(echo "$T_LO" | tr 'A-Z' 'a-z') $D_LO°" -C GRAY4
		else
			dx0=$((40 + (dk * 678) / 6)) dcx=$((40 + (dk * 678) / 6 + 56))
			fb_rect $(($1 + 8)) "$dx0" 2 142 GRAYD
			if [ "$dk" = 2 ]; then dnm=$T_DAY2S; else dnm=$(wd_upper "$D_WD"); fi
			dnp=$(fit_px "$F_BOLD" 25 104 "$dnm")
			fb_ctext "$F_BOLD" "$dnp" $(($1 + 22 - dnp / 2)) "$dcx" "$dnm"
			draw_icon $((dcx - 28)) $(($1 + 68 - 28)) 56
			dhp=$(fit_px "$F_BOLD" 45 106 "$D_HI°")
			fb_ctext "$F_BOLD" "$dhp" $(($1 + 110 - dhp / 2)) "$dcx" "$D_HI°"
			fb_ctext "$F_REG" 29 $(($1 + 144 - 14)) "$dcx" "$D_LO°" -C GRAY4
		fi
		dk=$((dk + 1))
	done
}

# Warning band of the landscape screen (v2.069), 424 x 74 at the top of the left panel: the
# first code still on, with "+N" when there are more (a tap shows them all). Light gray for
# yellow, medium gray for orange and red (ui/l-avert-1.png, l-avert-2.png), the triangle, "COD
# GALBEN · VÂNT" in bold and the period under it. Sets WARN_SHOWN and the tap box.
draw_warn_band_l() {
	WARN_SHOWN=0
	rm -f "$STATE/warnbox"
	[ "${WARNINGS:-1}" = 1 ] && [ -f "$WARN_ENV" ] || return 0
	WARN_N=0
	. "$WARN_ENV"
	nowe=$(date +%s)
	wk=1 wn=0 wfirst=""
	while [ "$wk" -le "${WARN_N:-0}" ]; do
		eval "wend=\${WARN${wk}_END:-\$WARN${wk}_UNTIL}"
		[ "${wend:-0}" -gt "$nowe" ] && { wn=$((wn + 1)); [ -z "$wfirst" ] && wfirst=$wk; }
		wk=$((wk + 1))
	done
	[ "$wn" -gt 0 ] || return 0
	eval "wlv=\$WARN${wfirst}_LEVEL wty=\$WARN${wfirst}_TYPE wfr=\$WARN${wfirst}_FROM wun=\$WARN${wfirst}_UNTIL"
	set -- $T_WARN
	case $wlv in 1) wname=$1 ;; 2) wname=$2 ;; *) wname=$3 ;; esac
	if [ "$UI_LANG" = en ]; then wlab="$wname $T_WARNCODE"; else wlab="$T_WARNCODE $wname"; fi
	wlab="$wlab · $(warn_type_up "$wty")"
	[ "$wn" -gt 1 ] && wlab="$wlab +$((wn - 1))"
	wper="$(warn_day "$wfr") – $(warn_day "$wun")"
	# Warnings fetched over 2 hours ago (MeteoAlarm not answering): a discreet note.
	wage=$(warn_age_h)
	if [ -n "$wage" ]; then
		if [ "$UI_LANG" = en ]; then wper="$wper · old $wage h"; else wper="$wper · vechi $wage h"; fi
	fi
	wb=1
	[ "$wlv" -ge 2 ] && wb=2
	fb_image "$DIR/ui/l-avert-$wb.png" 56 56 424 74
	fb_image "$DIR/ui/p-triunghi-$wb.png" 68 73 40 40
	wlp=$(fit_px "$F_BOLD" 27 352 "$wlab")
	fb_ltext "$F_BOLD" "$wlp" $((78 - wlp / 2)) 118 "$wlab" -O
	wpp=$(fit_px "$F_REG" 25 352 "$wper")
	wpc=GRAY4
	[ "$wb" = 2 ] && wpc=BLACK
	fb_ltext "$F_REG" "$wpp" $((107 - wpp / 2)) 118 "$wper" -O -C "$wpc"
	echo "$wfirst 64 52 416 82" >"$STATE/warnbox"
	WARN_SHOWN=1
}

# The left panel of the landscape screen (v2.069): the warning band, the icon (170 px; 200 px
# when there is no band), the temperature (200 px digits, "°C" 50 px), then description, feels
# like and wind, max / min, and the city (the two light lines are in the chrome).
draw_panel_l() {
	draw_warn_band_l
	ICON=$NOW_ICON
	if [ "$WARN_SHOWN" = 0 ]; then draw_icon 168 90 200; else draw_icon 183 133 170; fi
	T_UR=25 T_UTOP=1
	temp_size 223 420
	draw_temp_at $((268 - T_W / 2)) 452
	T_UR=43 T_UTOP=0
	dpx=$(fit_px "$F_BOLD" 38 408 "$NOW_DESC")
	fb_ltext "$F_BOLD" "$dpx" $((521 - dpx / 2)) 64 "$NOW_DESC"
	fw_l="$feels_m"
	[ -n "$wind_m" ] && fw_l="${fw_l:+$fw_l · }$wind_m"
	[ -n "$fw_l" ] && fb_ltext "$F_REG" "$(fit_px "$F_REG" 27 408 "$fw_l")" 546 64 "$fw_l"
	[ -n "$hilo" ] && fb_ltext "$F_REG" 27 583 64 "$hilo"
	cpx=$(fit_px "$F_BOLD" 38 408 "$CITY_LABEL")
	fb_ltext "$F_BOLD" "$cpx" $((691 - cpx / 2)) 64 "$CITY_LABEL"
}

# The two 3-hour boxes (225 x 176 at x 516 and 759): a box for each 3-hour group with
# precipitation (rain_groups, the nearest first: time span, icon, chance, amount, the wet
# hours), the boxes left take the next days (tomorrow, the day after: icon, high, low,
# description).
draw_caps_l() {
	ck=0
	if [ -n "$rain_text" ]; then
		rain_groups >"$STATE/raingroups"
		while read -r rg_f rg_t rg_p rg_m rg_wf rg_wt rg_s rg_h; do
			[ "$ck" -lt 2 ] || break
			cx0=$((516 + ck * 243)) ccx=$((516 + ck * 243 + 112))
			cpx=$(fit_px "$F_BOLD" 27 200 "$rg_f–$rg_t")
			fb_ctext "$F_BOLD" "$cpx" $((166 - cpx / 2)) "$ccx" "$rg_f–$rg_t" -O
			if [ "$rg_s" = 1 ]; then ICON=snow; else ICON=rain; fi
			draw_icon $((cx0 + 8)) 190 90
			ctp=$(fit_px "$F_BOLD" 51 112 "$rg_p%")
			fb_rtext "$F_BOLD" "$ctp" $((233 - ctp / 2)) $((cx0 + 209)) "$rg_p%" -O
			fb_rtext "$F_REG" 25 261 $((cx0 + 209)) "$(mm_text "$rg_m")" -O -C GRAY4
			rg_hl=$(echo "$rg_h" | sed 's/,/, /g')
			fb_ctext "$F_REG" "$(fit_px "$F_REG" 25 205 "$rg_hl")" 292 "$ccx" "$rg_hl" -O
			ck=$((ck + 1))
		done <"$STATE/raingroups"
	fi
	cd_n=1
	while [ "$ck" -lt 2 ]; do
		day_data "$cd_n"
		[ -n "$D_WD" ] || break
		cx0=$((516 + ck * 243)) ccx=$((516 + ck * 243 + 112))
		if [ "$cd_n" = 1 ]; then cdt=$T_DAY1; else cdt=$T_DAY2; fi
		fb_ctext "$F_BOLD" 27 153 "$ccx" "$cdt" -O
		draw_icon $((cx0 + 8)) 190 90
		ctp=$(fit_px "$F_BOLD" 51 112 "$D_HI°")
		fb_rtext "$F_BOLD" "$ctp" $((233 - ctp / 2)) $((cx0 + 209)) "$D_HI°" -O
		fb_rtext "$F_REG" 25 261 $((cx0 + 209)) "$(echo "$T_LO" | tr 'A-Z' 'a-z') $D_LO°" -O -C GRAY4
		fb_ctext "$F_REG" "$(fit_px "$F_REG" 25 205 "$DESC")" 292 "$ccx" "$DESC" -O
		ck=$((ck + 1)) cd_n=$((cd_n + 1))
	done
}

# The "good hours outside" row (468 x 54 at y 337): sun, label, the hours (W_GOOD).
draw_good_l() {
	ICON=clear-day
	draw_icon 530 341 46
	case $W_GOOD in
	"") g_v="–" ;;
	none) if [ "${W_GOOD_TMR:-0}" = 1 ]; then g_v=$T_NOGOODT; else g_v=$T_NOGOOD; fi ;;
	*) g_v=$W_GOOD; [ "${W_GOOD_TMR:-0}" = 1 ] && g_v="$T_TMR $W_GOOD" ;;
	esac
	gl_x=$((586 + $(tw_c "$F_REG" 25 "$T_GOODS") + 16))
	gl_p=$(fit_px "$F_BOLD" 31 $((968 - gl_x)) "$g_v")
	if [ "$gl_p" -lt 27 ]; then
		# A long value ("tomorrow 12:00–15:00"): the label gets smaller first.
		gl_x=$((586 + $(tw_c "$F_REG" 20 "$T_GOODS") + 12))
		gl_p=$(fit_px "$F_BOLD" 31 $((968 - gl_x)) "$g_v")
		fb_ltext "$F_REG" 20 355 586 "$T_GOODS" -C GRAY4
	else
		fb_ltext "$F_REG" 25 352 586 "$T_GOODS" -C GRAY4
	fi
	fb_rtext "$F_BOLD" "$gl_p" $((364 - gl_p / 2)) 968 "$g_v"
}

# Which of the four contents the third bottom box shows: 0 sun, 1 moon, 2 air quality,
# 3 pollen; they take turns every quarter of an hour (each full refresh shows the next one).
# ALT_BOXES=0: always the sun.
box_idx() {
	[ "${ALT_BOXES:-1}" = 1 ] || { echo 0; return 0; }
	set -- $(date '+%H %M')
	echo $((((${1#0} * 60 + ${2#0}) / 15) % 4))
}

# A box of the bottom row: title in gray bold capitals under the top edge. box_title CENTER_X TEXT
box_title() {
	bt_p=$(fit_px "$F_BOLD" 25 128 "$2")
	fb_ctext "$F_BOLD" "$bt_p" $((428 - bt_p / 2)) "$1" "$2" -O -C GRAY5
}

# Big number with the level word under it and a scale of N boxes (landscape bottom row):
# draw_level_box_l CENTER_X VALUE LEVEL N TEXTS ("a|b|c": the level names). No VALUE or LEVEL 0:
# "–" and an empty scale.
draw_level_box_l() {
	lb_w=21
	[ "$4" -gt 5 ] && lb_w=16
	lb_l=$(($1 - ($4 * lb_w + ($4 - 1) * 4) / 2))
	if [ -n "$2" ] && [ "$3" -gt 0 ]; then
		lb_p=$(fit_px "$F_BOLD" 62 124 "$2")
		fb_ctext "$F_BOLD" "$lb_p" $((510 - lb_p / 2)) "$1" "$2"
		lb_t=$(echo "$5" | cut -d'|' -f"$3")
		fb_ctext "$F_REG" "$(fit_px "$F_REG" 25 138 "$lb_t")" 580 "$1" "$lb_t"
		draw_scale "$lb_l" 626 "$4" "$3" "$lb_w"
	else
		fb_ctext "$F_BOLD" 62 480 "$1" "–"
		draw_scale "$lb_l" 626 "$4" 0 "$lb_w"
	fi
}

# The bottom row (v2.069): pressure, UV (humidity at night or under a clouded sky) and a third
# box that takes turns between the sun, the moon, the air quality and the pollen. The box for an
# earthquake is not here yet (no data source).
draw_bottom_l() {
	POLLEN_LVL=0 POLLEN_PLANT="" AIR_UV="" AIR_AQI=""
	[ -f "$POLLEN_ENV" ] && . "$POLLEN_ENV"
	# Pressure: the number, what the barometer says for the next hours and the change.
	box_title 590 "$T_PRESS"
	fb_image "$DIR/ui/ic-presiune.png" 562 476 56 40
	if [ -n "$W_PRESS" ]; then
		pr_p=$(fit_px "$F_BOLD" 51 128 "$W_PRESS")
		fb_ctext "$F_BOLD" "$pr_p" $((568 - pr_p / 2)) 590 "$W_PRESS"
		[ -n "$W_PRESS_TR" ] && fb_ctext "$F_REG" "$(fit_px "$F_REG" 25 138 "$(echo "$T_PRESSTR" | cut -d'|' -f"$W_PRESS_TR")")" 599 590 "$(echo "$T_PRESSTR" | cut -d'|' -f"$W_PRESS_TR")"
		if [ -n "$W_PRESS_D" ]; then
			case $W_PRESS_D in -*) pd_t="−${W_PRESS_D#-}" ;; 0) pd_t=0 ;; *) pd_t="+$W_PRESS_D" ;; esac
			fb_ctext "$F_REG" 25 629 590 "$pd_t hPa / 4 h" -C GRAY4
		fi
	else
		fb_ctext "$F_BOLD" 51 543 590 "–"
	fi
	# UV index: only in the daytime under a clear, mostly clear or partly cloudy sky (codes 0-2),
	# else the relative humidity.
	sb_uv=${AIR_UV:-$W_UV}
	[ "$W_IS_DAY" = 1 ] && [ "${W_CODE:-3}" -le 2 ] 2>/dev/null || sb_uv=""
	if [ -n "$sb_uv" ]; then
		box_title 748 "$T_UV"
		ICON=clear-day
		draw_icon 716 468 64
		if [ "$sb_uv" -le 2 ]; then uvl=1; elif [ "$sb_uv" -le 5 ]; then uvl=2
		elif [ "$sb_uv" -le 7 ]; then uvl=3; elif [ "$sb_uv" -le 10 ]; then uvl=4; else uvl=5; fi
		fb_ctext "$F_BOLD" 51 543 748 "$sb_uv"
		uvw=$(echo "$T_UVLV" | cut -d'|' -f"$uvl")
		fb_ctext "$F_REG" "$(fit_px "$F_REG" 25 138 "$uvw")" 599 748 "$uvw"
		[ -n "$W_HUM" ] && fb_ctext "$F_REG" 25 629 748 "$T_HUMS $W_HUM%" -C GRAY4
	else
		box_title 748 "$T_HUM"
		ICON=drizzle
		draw_icon 716 468 64
		if [ -n "$W_HUM" ]; then
			if [ "$W_HUM" -lt 25 ]; then hul=1; elif [ "$W_HUM" -lt 40 ]; then hul=2
			elif [ "$W_HUM" -le 60 ]; then hul=3; elif [ "$W_HUM" -le 80 ]; then hul=4; else hul=5; fi
			fb_ctext "$F_BOLD" 51 543 748 "$W_HUM%"
			huw=$(echo "$T_HUMLV" | cut -d'|' -f"$hul")
			fb_ctext "$F_REG" "$(fit_px "$F_REG" 25 138 "$huw")" 599 748 "$huw"
		else
			fb_ctext "$F_BOLD" 51 543 748 "–"
		fi
	fi
	# Third box.
	case $(box_idx) in
	0 | 1)
		if [ "$(box_idx)" = 1 ]; then
			box_title 908 "$T_MOON"
			moon_times
			sb_r=$M_RISE sb_s=$M_SET
		else
			box_title 908 "$T_SUN"
			sb_r=$W_SUNRISE sb_s=$W_SUNSET
		fi
		fb_ctext "$F_REG" 25 470 908 "$T_SUNRISE" -C GRAY4
		fb_ctext "$F_BOLD" 34 497 908 "$(clock_fmt "$sb_r")"
		fb_ctext "$F_REG" 25 565 908 "$T_SUNSET" -C GRAY4
		fb_ctext "$F_BOLD" 34 592 908 "$(clock_fmt "$sb_s")"
		;;
	2)
		# European AQI: 0-20 good, 20-40 fair, 40-60 moderate, 60-80 poor, 80-100 very poor.
		box_title 908 "$T_AQI"
		aq_l=0
		if [ -n "$AIR_AQI" ]; then
			aq_l=$((AIR_AQI / 20 + 1))
			[ "$aq_l" -gt 6 ] && aq_l=6
		fi
		draw_level_box_l 908 "$AIR_AQI" "$aq_l" 6 "$T_AQILV"
		;;
	3)
		box_title 908 "$T_POLLEN"
		if [ "${POLLEN_LVL:-0}" -gt 0 ]; then
			fb_ctext "$F_BOLD" 31 530 908 "$(echo "$T_POLLV" | cut -d'|' -f"$POLLEN_LVL")"
			pp=$T_NOPOLLEN
			[ -n "$POLLEN_PLANT" ] && pp=$(plant_name "$POLLEN_PLANT")
			fb_ctext "$F_REG" 25 575 908 "$pp"
		else
			fb_ctext "$F_BOLD" 31 530 908 "–"
			fb_ctext "$F_REG" 25 575 908 "$T_NODATA2"
		fi
		draw_scale $((908 - 60)) 626 4 "${POLLEN_LVL:-0}" 27
		;;
	esac
}

# Landscape screen (v2.069, mock-up approved on 2 Dec 2026): the framed panel on the left with the
# current weather; on the right the clock, then (simple view) two 3-hour boxes, the good hours
# outside and the bottom row, or (5-day view) the day cards.
draw_landscape() {
	if [ -z "$ST_FETCHED" ]; then chrome=l-nou
	elif [ "$LAYOUT" = weather ]; then chrome=l-nou-5zile
	else chrome=l-nou-simplu; fi
	draw_chrome "$chrome"
	draw_swipe_dots
	draw_clock
	draw_date
	if [ -z "$ST_FETCHED" ]; then
		fb_text "$F_BOLD" 36 360 40 524 "$T_LOADING"
		return 0
	fi
	draw_panel_l
	case $chrome in
	l-nou-5zile)
		for lc in "516|1|$T_DAY1" "758|2|$T_DAY2"; do
			lx=${lc%%|*} lr=${lc#*|}
			day_data "${lr%%|*}"
			[ -n "$D_WD" ] || continue
			fb_head 156 48 $((lx + 113)) 190 "${lr#*|}"
			draw_icon $((lx + 113 - 55)) 214 110
			ltp=$(fit_px "$F_BOLD" 50 210 "$D_HI° / $D_LO°")
			fb_ctext "$F_BOLD" "$ltp" $((332 + (50 - ltp) * 6 / 10)) $((lx + 113)) "$D_HI° / $D_LO°" -O
		done
		draw_day_cols 3 510 160 416 488 82 606 36 46
		;;
	*)
		draw_caps_l
		draw_good_l
		draw_bottom_l
		;;
	esac
}

# Status inputs: battery level, charging, weather fetch time and whether it is stale.
# Sources $WEATHER_ENV. STATUS_KEY changes exactly when the status texts would look different.
# 2.069: the charging / protection message (ST_CHG, ST_PROT) changes on the screen only when the
# new state has lasted CHG_STABLE_SECS (300 s). A socket that cuts the current for a few seconds
# at a time made "Protecție ON" appear and disappear 577 times in two days. ST_CHG_RAW stays the
# raw reading (plug_track). The first reading is taken as it is.
chg_debounce() {
	cd_raw="${ST_CHG:-0} ${ST_PROT:-0}"
	cd_now=$(date +%s)
	cd_shown=$(cat "$STATE/chg_shown" 2>/dev/null)
	if [ -z "$cd_shown" ]; then
		cd_shown=$cd_raw
		echo "$cd_raw" >"$STATE/chg_shown"
		echo "$cd_raw" >"$STATE/chg_raw"
		echo "$cd_now" >"$STATE/chg_since"
	fi
	if [ "$cd_raw" != "$(cat "$STATE/chg_raw" 2>/dev/null)" ]; then
		echo "$cd_raw" >"$STATE/chg_raw"
		echo "$cd_now" >"$STATE/chg_since"
	fi
	if [ "$cd_raw" != "$cd_shown" ]; then
		cd_since=$(cat "$STATE/chg_since" 2>/dev/null)
		if [ $((cd_now - ${cd_since:-$cd_now})) -ge "${CHG_STABLE_SECS:-300}" ]; then
			log "status: charge message $cd_shown -> $cd_raw (stable $((cd_now - cd_since)) s)"
			cd_shown=$cd_raw
			echo "$cd_shown" >"$STATE/chg_shown"
		fi
	fi
	set -- $cd_shown
	ST_CHG=$1 ST_PROT=$2
}

read_status() {
	ST_FETCHED="" ST_OFFLINE=0
	if [ -f "$WEATHER_ENV" ]; then
		. "$WEATHER_ENV"
		ST_FETCHED=$W_FETCHED
		# Stale after two missed fetches (plus 5 minutes of slack).
		[ $(($(date +%s) - W_FETCHED)) -gt $(($(weather_minutes) * 120 + 300)) ] && ST_OFFLINE=1
	fi
	ST_LVL=$(lipc-get-prop com.lab126.powerd battLevel 2>/dev/null)
	ST_CHG=$(lipc-get-prop com.lab126.powerd isCharging 2>/dev/null)
	ST_CHG_RAW=$ST_CHG
	ST_BUSY=0
	[ -f "$STATE/fetching" ] && ST_BUSY=1
	[ -f "$STATE/wifirestart" ] && ST_BUSY=2
	ST_SRC=${W_SOURCE:-om}
	ST_PROT=0
	[ -f "$STATE/protect" ] && ST_PROT=1
	chg_debounce
	STATUS_KEY="$ST_LVL $ST_CHG $ST_PROT $ST_FETCHED $ST_OFFLINE $ST_BUSY $ST_SRC"
}

# Battery (black glyph, bold percentage, "Se încarcă" / "Încarcă bateria" in bold) ending at
# BAT_R, and the "actualizat 14:15" text (black and bold, "! fără date din", when stale).
# Portrait: both in the footer; landscape: the update time under the divider, top right.
draw_status() {
	DRAWN_STATUS=$STATUS_KEY
	bat_left=$BAT_R
	if [ -n "$ST_LVL" ]; then
		gx=$((BAT_R - 44)) gy=$BAT_Y
		fill=$((ST_LVL * 30 / 100))
		[ "$fill" -lt 2 ] && fill=2
		fb_rect "$gy" "$gx" 40 20 BLACK
		fb_rect $((gy + 2)) $((gx + 2)) 36 16 WHITE
		fb_rect $((gy + 5)) $((gx + 5)) "$fill" 10 BLACK
		fb_rect $((gy + 6)) $((gx + 40)) 4 8 BLACK
		fb_rtext "$F_BOLD" 26 $((gy - 4)) $((gx - 7)) "$ST_LVL%"
		bat_left=$RTEXT_LEFT
		# Protection, charging or "charge me": one white rounded box (like the code boxes), the
		# same size for all three, so a new message covers the previous one (v2.067).
		msg=""
		# Without the charger no box, except "charge me" under BATT_LOW (25%).
		if [ "$ST_PROT" = 1 ] && [ "$ST_CHG" = 1 ]; then
			# Charging stopped by the protection (powerd still says "charging").
			msg=$T_PROTECT
		elif [ "$ST_CHG" = 1 ]; then
			msg=$T_CHARGING
		elif [ "$ST_LVL" -lt "${BATT_LOW:-25}" ]; then
			msg=$T_CHARGEME
		fi
		if [ -n "$msg" ]; then
			set -- $ST1
			pmax=$((bat_left - 10 - $2 - 4))
			ppx=24
			for pt in "$T_PROTECT" "$T_CHARGING" "$T_CHARGEME"; do
				ppx=$(fit_px "$F_BOLD" "$ppx" $((pmax - 20)) "$pt")
			done
			pw=0
			for pt in "$T_PROTECT" "$T_CHARGING" "$T_CHARGEME"; do
				ptw=$(tw_c "$F_BOLD" "$ppx" "$pt")
				[ "$ptw" -gt "$pw" ] && pw=$ptw
			done
			pw=$((pw + 20))
			px0=$((bat_left - 12 - pw)) pt0=$((gy - 6)) ph=36
			if [ "$ORIENT" != landscape ]; then
				# Portrait (v2.069): a fixed box right of the localities button, regular text.
				ppx=$(fit_px "$F_REG" 25 $((P_PILL_W - 24)) "$msg")
				px0=$P_PILL_X pw=$P_PILL_W pt0=$((gy - 10)) ph=40
				fb_pill "$pt0" "$px0" "$pw" "$ph" WHITE
				fb_ctext "$F_REG" "$ppx" $((pt0 + (ph - ppx) / 2)) $((px0 + pw / 2)) "$msg" -O
			else
				# Landscape (v2.069): a fixed box under the cards, short regular text.
				[ "$msg" = "$T_PROTECT" ] && msg=$T_PROTECTS
				ppx=$(fit_px "$F_REG" 25 $((L_PILL_W - 24)) "$msg")
				px0=$L_PILL_X pw=$L_PILL_W pt0=$((gy - 12)) ph=40
				fb_pill "$pt0" "$px0" "$pw" "$ph" WHITE
				fb_ctext "$F_REG" "$ppx" $((pt0 + (ph - ppx) / 2)) $((px0 + pw / 2)) "$msg" -O
			fi
			bat_left=$px0
		fi
	fi
	font=$F_REG color=GRAY5 upd=""
	if [ "$ST_BUSY" = 2 ]; then
		upd=$T_WIFI
	elif [ "$ST_BUSY" = 1 ]; then
		upd=$T_UPDATING
	elif [ -n "$ST_FETCHED" ]; then
		when=$(date -d "@$ST_FETCHED" '+%H:%M' 2>/dev/null)
		[ "$CLK12" = 1 ] && when=$(clock_fmt "$when")
		upd="$T_UPDATED $when"
		# The fallback forecast says where it came from.
		[ "$ST_SRC" = met ] && upd="$upd · MET Norway"
		if [ "$ST_OFFLINE" = 1 ]; then
			font=$F_BOLD color=BLACK upd="! $T_NODATA $when"
		fi
	fi
	[ -n "$upd" ] || return 0
	if [ "$ORIENT" = landscape ]; then
		fb_rtext "$font" 25 "$UPD_Y" "$UPD_R" "$upd" -C "$color"
	else
		# Portrait (v2.069): top right, 22 px (FBInk 25), dark gray.
		[ "$color" = GRAY5 ] && color=GRAY4
		upx=$(fit_px "$font" 25 270 "$upd")
		fb_rtext "$font" "$upx" "$UPD_Y" "$UPD_R" "$upd" -C "$color"
	fi
}

# Geometry (canvas units) of the parts redrawn on their own: the clock band, the status texts,
# the pop-ups, the buttons and the light swipe zone.
set_bands() {
	BTN=64
	if [ "$ORIENT" = landscape ]; then
		# v2.069: clock 48 px (FBInk 54), date 22 px (25) under it, as in the mock-up.
		CLK_PX=54 CLOCK_TOP=21 CLK_R=826 CLK_L=560 CLOCK_H=54 DATE_Y=77 DATE_R=825 DATE_PX=25
		B_MENU="846 680" B_LIGHT="846 24" B_EXIT="920 24" B_CITY="920 680"
		MENU_X=604 MENU_Y=228 B_LIGHT_R=984
		# Menu tip: points down at the ☰ button (8 rows of 54 since 2.066).
		MENU_TIP="866 $((228 + 432 - 2)) jos"
		WARN_L=54 L_WARN_BOT=130
		BAT_R=836 BAT_Y=702 UPD_R=984 UPD_Y=113 L_PILL_X=516 L_PILL_W=190
		# ST1 reaches the left edge of the right column, so the longest battery message
		# ("Încarcă bateria") is wiped too when it changes.
		ST1="688 506 330 48" ST2="108 520 464 32"
		SW_TOP=60 SW_BOT=700
	else
		# v2.069: clock 48 px (FBInk 54), date 22 px (25) under it, as in the mock-up.
		CLK_PX=54 CLOCK_TOP=22 CLK_R=562 CLK_L=330 CLOCK_H=58 DATE_Y=80 DATE_R=562 DATE_PX=25
		B_MENU="40 24" B_LIGHT="580 24" B_EXIT="654 24" B_CITY="40 944"
		MENU_X=40 MENU_Y=104 B_LIGHT_R=718
		# Menu tip: points up at the ☰ button.
		MENU_TIP="60 92 sus"
		WARN_R=718
		# v2.069: the battery and its message box in the footer (box at x 112, 300 wide), the
		# update time top right, over the corner of the weather icon (ST2 is the icon's square:
		# refresh_status draws the icon again under the new text).
		BAT_R=718 BAT_Y=976 UPD_R=718 UPD_Y=132 P_PILL_X=112 P_PILL_W=300 P_WARN_BOT=548
		ST1="952 108 610 60" ST2="128 433 285 276"
		SW_TOP=110 SW_BOT=930
	fi
	MENU_W=380 MENU_H=432 LP_W=340 LP_H=150
	# Light bubble: right-aligned under the light button (its tip 222 px in, on the button).
	LP_X=$((B_LIGHT_R - LP_W)) LP_Y=98
}

# Redraw and refresh only the status texts, and only when they changed.
refresh_status() {
	# A pop-up may cover the status texts; closing it redraws the whole screen anyway.
	[ -f "$STATE/menu" ] && return 0
	read_status
	[ "$STATUS_KEY" = "$DRAWN_STATUS" ] && return 0
	for rs in "$ST1" "$ST2"; do
		[ -n "$rs" ] || continue
		set -- $rs
		fb_rect "$1" "$2" "$3" "$4" WHITE
	done
	# Portrait: ST2 is the weather icon's square (the update time is drawn over its corner).
	if [ "$ORIENT" != landscape ] && [ -n "$ST_FETCHED" ]; then
		describe "$W_CODE" "$W_IS_DAY" "$W_GUST"
		draw_icon 433 133 270
	fi
	draw_status
	for rs in "$ST1" "$ST2"; do
		[ -n "$rs" ] || continue
		set -- $rs
		fb_refresh "$1" "$2" "$3" "$4"
	done
}

# Minute tick between full redraws: clear, redraw and refresh only the clock band, and the
# status texts only when they changed; the rest of the screen is not touched.
draw_partial() {
	fb_rect "$CLOCK_TOP" "$CLK_L" $((CLK_R - CLK_L + 4)) "$CLOCK_H" WHITE
	draw_clock
	fb_refresh "$CLOCK_TOP" "$CLK_L" $((CLK_R - CLK_L + 4)) "$CLOCK_H"
	refresh_status
}

# Current-weather strings shared by the layouts: ICON, NOW_DESC, hilo, feels, wind, rain_text,
# PREC_SNOW (1 when the precipitation due is mostly snow) and CITY_LABEL.
prepare_now() {
	describe "$W_CODE" "$W_IS_DAY" "$W_GUST"
	NOW_DESC=$DESC NOW_ICON=$ICON
	hilo=""
	[ -n "$W_TMAX" ] && [ -n "$W_TMIN" ] && hilo="$T_HI $(tconv "$W_TMAX")° / $T_LO $(tconv "$W_TMIN")°"
	# "Resimțit 17°" and "Vânt 14 km/h" (mph with °F).
	feels="" wind=""
	if [ "${SHOW_FEELS:-1}" = 1 ]; then
		[ -n "$W_FEELS" ] && feels="$T_FEELS $(tconv "$W_FEELS")°"
		if [ -n "$W_WIND" ]; then
			if [ "$UNIT_T" = F ]; then
				wind="$T_WIND $(round "$(awk -v w="$W_WIND" 'BEGIN { print w * 0.621371 }')") mph"
			else
				wind="$T_WIND $(round "$W_WIND") km/h"
			fi
		fi
	fi
	# In capitals, like the box titles: "RESIMȚIT -7°", "MAX -1° / MIN -6°", "VÂNT 14 KM/H".
	feels_m=$feels wind_m=$wind
	feels=$(upper "$feels") hilo=$(upper "$hilo") wind=$(upper "$wind")
	CITY_LABEL=$(city_label)

	# Precipitation text when it is falling or expected within the lookahead window; snow when
	# it is snowing now or most of the wet hours bring snow.
	PREC_SNOW=${W_SNOW_MAJ:-0}
	if [ -n "$WET_NOW" ] || awk -v p="$W_PRECIP" 'BEGIN { exit !(p > 0) }'; then
		word=$T_RAINW
		if [ "$WET_NOW" = "Snowing now" ]; then word=$T_SNOWW PREC_SNOW=1; fi
		if [ -n "$W_RAIN_END" ] && [ "$W_RAIN_AT" = "${W_HOURS%% *}" ]; then
			rain_text="$word $T_UNTIL $W_RAIN_END"
		else
			rain_text="$word $T_NOW"
		fi
	else
		if [ "$PREC_SNOW" = 1 ]; then word=$T_SNOW wfrom=$T_SNOWFROM; else word=$T_RAIN wfrom=$T_RAINFROM; fi
		if [ -n "$W_RAIN_AT" ] && [ -n "$W_RAIN_END" ]; then
			rain_text="$word $W_RAIN_AT–$W_RAIN_END"
		elif [ -n "$W_RAIN_AT" ]; then
			rain_text="$wfrom $W_RAIN_AT"
		else
			rain_text=""
		fi
	fi
	ICON=$NOW_ICON
}

# draw FLASH: redraw and refresh the whole screen (FLASH=1: black flash, clears ghosting).
# Signature of what the screen shows, without the "updated" time, the battery and the clock
# (those are redrawn on their own): the weather, warnings, air, pollen, the settings and the
# hour (the rain boxes follow it). Two equal signatures: a full redraw would draw the same.
#
# 2.070: the Kindle's BusyBox has no cksum (the signature was always empty, so a changed screen
# was never noticed). The text is hashed with md5sum or sha1sum, whichever exists (looked for
# once, with command -v: no "not found" in the log); with neither, the text itself is compared.
SIG_CMD=""
sig_probe() {
	SIG_CMD=none
	for sp in md5sum sha1sum; do
		if command -v "$sp" >/dev/null 2>&1; then SIG_CMD=$sp; break; fi
	done
}

# The age in whole hours of the saved warnings when it is 2 or more; nothing otherwise (or when
# the age is not known: warnings saved by an older version).
warn_age_h() {
	wa_at=$(sed -n 's/^WARN_AT=//p' "$WARN_ENV" 2>/dev/null)
	case $wa_at in '' | *[!0-9]*) return 0 ;; esac
	wa_h=$((($(date +%s) - wa_at) / 3600))
	[ "$wa_h" -ge 2 ] && echo "$wa_h"
	return 0
}

screen_sig() {
	[ -n "$SIG_CMD" ] || sig_probe
	ss_txt=$({
		grep -v '^W_FETCHED=' "$WEATHER_ENV" 2>/dev/null
		grep -v '^WARN_AT=' "$WARN_ENV" 2>/dev/null
		cat "$POLLEN_ENV" "$STATE/moon.env" "$STATE/orient" "$STATE/rota" "$DIR"/*.sel 2>/dev/null
		echo "$ORIENT $(date +%H%j) $ST_OFFLINE $(cat "$STATE/lowbatt" 2>/dev/null) warnage=$(warn_age_h)"
	})
	if [ "$SIG_CMD" = none ]; then
		SCREEN_SIG=$ss_txt
	else
		SCREEN_SIG=$(echo "$ss_txt" | $SIG_CMD | cut -c1-40)
	fi
}

# 0 when a full redraw is due: the screen content changed since the last one, or it is long
# since the last flash (GHOST_HOURS, against ghosting; 0 = never). Otherwise 1: nothing to
# redraw, only the clock and the status texts (draw_partial).
screen_changed() {
	read_status
	screen_sig
	SC_FLASH=0
	[ "$SCREEN_SIG" != "$LAST_SIG" ] && return 0
	# Long since the last flash: SC_FLASH=1 (the caller draws with the black flash).
	[ "${GHOST_HOURS:-6}" -gt 0 ] && [ $(($(date +%s) - ${LAST_FLASH:-0})) -ge $((${GHOST_HOURS:-6} * 3600)) ] && { SC_FLASH=1; return 0; }
	return 1
}

# Landscape, ALT_BOXES=1: 0 when the rotating box (sun / moon / air quality / pollen, every
# quarter of an hour) shows another content than on the screen.
box_changed() {
	[ "$ORIENT" = landscape ] && [ "${ALT_BOXES:-1}" = 1 ] && [ "$(box_idx)" != "$LAST_BOX" ]
}

# Redraw the screen into the framebuffer but refresh only the rotating box (canvas units).
BOX_LEFT=822 BOX_TOP=390 BOX_W=172 BOX_H=290
draw_box() {
	flash=2
	draw_base
	finish_draw
}

draw() {
	flash=$1
	draw_base
	finish_draw
}

# The whole screen into the framebuffer, without refreshing it (draw, and under the city picker).
draw_base() {
	touch "$STATE/drawing"
	read_status
	fbink -q -b -k >/dev/null 2>&1
	if [ -n "$ST_FETCHED" ]; then
		prepare_now
	fi
	if [ "$ORIENT" = landscape ]; then draw_landscape; else draw_portrait; fi
	draw_lowbatt
}

# Status, then push everything to the screen (FLASH=1: black flash against ghosting).
finish_draw() {
	draw_status
	# Remember what this screen showed (screen_sig) and when it last flashed (screen_changed).
	screen_sig
	LAST_SIG=$SCREEN_SIG
	[ "$flash" = 1 ] && LAST_FLASH=$(date +%s)
	LAST_BOX=$(box_idx)
	# The city picker opened while this screen was being drawn: put it back on top.
	[ -f "$STATE/picker" ] && draw_picker
	# So did a pop-up: draw it again (2.06 dropped its state here, so a ☰ menu opened during a
	# redraw stayed on screen but ignored taps). The screen saved under it is older than this
	# one, so closing it redraws instead.
	case $(cut -d' ' -f1 "$STATE/menu" 2>/dev/null) in
	main)
		rm -f "$STATE/under.fb"
		draw_menu
		;;
	light)
		rm -f "$STATE/under.fb"
		draw_light_popup
		;;
	warn)
		rm -f "$STATE/under.fb" "$STATE/under.band"
		draw_warn_popup || rm -f "$STATE/menu"
		;;
	esac
	# The touch panel reports false taps while the whole screen refreshes (2.068: the log had
	# taps at the screen's top edge at each quarter hour, two of them on ✕, which closed the
	# app). touch_watch ignores taps up to TAP_QUIET seconds after this mark.
	date +%s >"$STATE/refreshing"
	if [ "$flash" = 1 ]; then
		fbink -q -f -s >/dev/null 2>&1
	elif [ "$flash" = 2 ]; then
		# Only the rotating box (landscape, third box of the bottom row): its rectangle.
		fb_refresh "$BOX_TOP" "$BOX_LEFT" "$BOX_W" "$BOX_H"
	else
		fbink -q -s >/dev/null 2>&1
	fi
	date +%s >"$STATE/refreshing"
	# The warnings bubble, drawn ahead for a quick tap (not while something is open on top).
	if [ -f "$STATE/picker" ] || [ -f "$STATE/menu" ]; then
		rm -f "$STATE/warnpop.band"
	else
		warn_prepare
	fi
	rm -f "$STATE/drawing"
}

# --- Menu and light pop-up -----------------------------------------------------
# One pop-up at a time; $STATE/menu holds "main TOKEN" or "light TOKEN". Each closes by itself
# (MENU_SECONDS / LIGHT_SECONDS after the last tap or swipe); closing puts back the screen
# saved under it (fb_save / fb_restore).

# Rows of the ☰ menu, by id: o orientation, v view, f flip, r refresh, t °C/°F, c 12h/24h,
# l language. The first four are in the order last used (like the favourite cities), from
# o v f r at each start ($STATE/menuorder); t c p l stay at the bottom (p: Protecție 80%, 2.066).
menu_ids() {
	mi=$(cat "$STATE/menuorder" 2>/dev/null)
	echo "${mi:-o v f r} t c p l"
}

# menu_used ID: one of the first four goes to the top.
menu_used() {
	case $1 in o | v | f | r) ;; *) return 0 ;; esac
	mu=$1
	for mi in $(menu_ids); do
		case $mi in "$1" | t | c | p | l) ;; *) mu="$mu $mi" ;; esac
	done
	echo "$mu" >"$STATE/menuorder"
}

menu_labels() {
	# Each row names the choice a tap switches to, not the current one.
	if [ "$LAYOUT" = weather ]; then ml_v=$T_V_SIMPLE; else ml_v=$T_V_LIST; fi
	if [ "$ORIENT" = landscape ]; then ml_o=$T_O_P; else ml_o=$T_O_L; fi
	if [ "$CLK12" = 1 ]; then ml_c=24h; else ml_c=12h; fi
	if [ "$UNIT_T" = F ]; then ml_t=C; else ml_t=F; fi
	ml_out=""
	for mi in $(menu_ids); do
		case $mi in
		o) ml="$T_M_ORIENT $ml_o" ;;
		v) ml="$T_M_VIEW $ml_v" ;;
		f) ml=$T_M_FLIP ;;
		r) ml=$T_M_REFRESH ;;
		t) ml="$T_M_TEMP °$ml_t" ;;
		c) ml="$T_M_CLOCK $ml_c" ;;
		p)
			if [ "$(cat "$PROTECT_SEL" 2>/dev/null)" = 0 ]; then ml=$T_M_PROT_ON; else ml=$T_M_PROT_OFF; fi
			;;
		*) ml=$T_M_LANG ;;
		esac
		ml_out="$ml_out${ml_out:+|}$ml"
	done
	echo "$ml_out"
}

# Speech bubble like the light panel: the tip (drawn after the box, over its outline) points
# at the ☰ button.
draw_menu() {
	fb_image "$DIR/ui/meniu.png" "$MENU_X" "$MENU_Y" "$MENU_W" "$MENU_H"
	set -- $MENU_TIP
	fb_image "$DIR/ui/varf-$3.png" "$1" "$2" 24 14
	mrow=0
	# Labels first: menu_labels splits on spaces, so not under IFS='|'.
	dm_l=$(menu_labels)
	IFS='|'
	set -- $dm_l
	unset IFS
	for ml in "$@"; do
		fb_ltext "$F_REG" 28 $((MENU_Y + mrow * 54 + 9)) $((MENU_X + 22)) "$ml" -O
		mrow=$((mrow + 1))
	done
	fb_refresh $((MENU_Y - 12)) "$MENU_X" "$MENU_W" $((MENU_H + 24))
}

# One bubble for every code (a tap on any warning box, 2.064): red first, then orange and
# yellow; for each level its code band, every type with its own period, and what the code means
# (ANM's wording); the source and Close at the bottom. It grows downwards to hold them all.
# Drawn ahead after each full drawing (warn_prepare), so a tap only copies it to the screen.
warn_meaning() {
	if [ "$UI_LANG" = en ]; then
		case $1 in
		1) echo "Weather usual for the area, but potentially dangerous|for some activities. Take care in exposed places." ;;
		2) echo "Dangerous weather of high intensity. Be very careful,|avoid needless travel and follow the forecasts." ;;
		*) echo "Dangerous weather of very high intensity. Take protective|measures and follow the instructions of the authorities." ;;
		esac
	else
		case $1 in
		1) echo "Fenomene obișnuite pentru zonă, dar potențial periculoase|pentru anumite activități. Atenție în zonele expuse." ;;
		2) echo "Fenomene periculoase, de intensitate mare. Fiți vigilenți,|evitați deplasările inutile și urmăriți prognozele." ;;
		*) echo "Fenomene periculoase, de intensitate foarte mare. Luați|măsuri de protecție și urmați indicațiile autorităților." ;;
		esac
	fi
}

# Bubble sizes (canvas px): width, a level's band and gap, a type row, a line of the meaning,
# the source line and the Close row. ui/bula-sus.png and bula-jos.png are its rounded ends.
WB_W=700 WB_BAND=56 WB_ROW=44 WB_LINE=33 WB_SRC=38 WB_CLOSE=62

# draw_warn_popup [noref]: draws the bubble and writes its place ("left top width height") to
# $STATE/warnpop; noref leaves the screen as it is (warn_prepare). 1 when no code is on.
draw_warn_popup() {
	wp_ref=$1
	[ -f "$WARN_ENV" ] || return 1
	WARNE_N=0
	. "$WARN_ENV"
	nowe=$(date +%s)
	# Codes still on, as "level type from until|" (the list is red first, then by start).
	wp_codes="" wp_levels="" wi=1
	while [ "$wi" -le "${WARNE_N:-0}" ]; do
		eval "set -- \$WARNE$wi"
		wi=$((wi + 1))
		[ "${4:-0}" -gt "$nowe" ] || continue
		wp_codes="$wp_codes$1 $2 $3 $4|"
		case " $wp_levels " in *" $1 "*) ;; *) wp_levels="$wp_levels $1" ;; esac
	done
	[ -n "$wp_codes" ] || return 1
	# Height: each level's band, its rows and its meaning, a gap between levels.
	wbh=14
	for wl in $wp_levels; do
		wn=0
		IFS='|'
		for wc in $wp_codes; do [ "${wc%% *}" = "$wl" ] && wn=$((wn + 1)); done
		wm=$(warn_meaning "$wl")
		set -- $wm
		unset IFS
		wbh=$((wbh + WB_BAND + wn * WB_ROW + $# * WB_LINE + 18))
	done
	wbh=$((wbh + WB_SRC + WB_CLOSE))
	# Too tall for the screen (three levels in landscape): without the source line.
	wsrc=1
	[ "$wbh" -gt $((CH - 8)) ] && wbh=$((wbh - WB_SRC)) wsrc=0
	# Under the last box, the tip pointing at it; moved up (without a tip) when it would not fit.
	wnb=$(wc -l <"$STATE/warnbox" 2>/dev/null)
	wbt=$((L_WARN_BOT + 14))
	[ "$ORIENT" != landscape ] && wbt=$((P_WARN_BOT + 14))
	wtip=1
	if [ $((wbt + wbh)) -gt $((CH - 8)) ]; then
		wbt=$((CH - 8 - wbh)) wtip=0
		[ "$wbt" -lt 8 ] && wbt=8
	fi
	if [ "$ORIENT" = landscape ]; then
		wbl=$WARN_L wtx=$((WARN_L + 60))
	else
		wbl=$((WARN_R - WB_W)) wtx=$((WARN_R - 120))
	fi
	echo "$wbl $wbt $WB_W $wbh" >"$STATE/warnpop"
	fb_image "$DIR/ui/bula-sus.png" "$wbl" "$wbt" "$WB_W" 16
	fb_rect $((wbt + 16)) "$wbl" "$WB_W" $((wbh - 32)) BLACK
	fb_rect $((wbt + 16)) $((wbl + 2)) $((WB_W - 4)) $((wbh - 32)) WHITE
	fb_image "$DIR/ui/bula-jos.png" "$wbl" $((wbt + wbh - 16)) "$WB_W" 16
	[ "$wtip" = 1 ] && fb_image "$DIR/ui/varf-sus.png" "$wtx" $((wbt - 12)) 24 14
	wy=$((wbt + 14))
	set -- $T_WARN
	wnames="$1 $2 $3"
	for wl in $wp_levels; do
		# A gray line between levels.
		[ "$wy" -gt $((wbt + 14)) ] && fb_rect $((wy - 10)) $((wbl + 16)) $((WB_W - 32)) 2 GRAY9
		set -- $wnames
		case $wl in 1) wname=$1 ;; 2) wname=$2 ;; *) wname=$3 ;; esac
		if [ "$UI_LANG" = en ]; then wlab="$wname $T_WARNCODE"; else wlab="$T_WARNCODE $wname"; fi
		wbw=$(($(tw_c "$F_BOLD" 33 "$wlab") + 26))
		wfill=""
		[ "$wl" -ge 2 ] && wfill=GRAYA
		fb_pill "$wy" $((wbl + 18)) "$wbw" 44 $wfill
		fb_ltext "$F_BOLD" 33 $((wy + 5)) $((wbl + 31)) "$wlab" -O
		[ "$wl" -ge 3 ] && fb_image "$DIR/ui/atentie.png" $((wbl + 30 + wbw)) $((wy + 1)) 46 42
		wy=$((wy + WB_BAND))
		# One row a type: the type in bold capitals, its own period at the right.
		IFS='|'
		for wc in $wp_codes; do
			unset IFS
			set -- $wc
			[ "$1" = "$wl" ] || continue
			wtx2=$(warn_type_up "$2")
			wper="$(warn_day "$3") – $(warn_day "$4")"
			wtp=$(fit_px "$F_BOLD" 31 300 "$wtx2")
			fb_ltext "$F_BOLD" "$wtp" $((wy + (31 - wtp) / 2)) $((wbl + 24)) "$wtx2" -O
			fb_rtext "$F_REG" 29 $((wy + 1)) $((wbl + WB_W - 24)) "$wper" -O
			wy=$((wy + WB_ROW))
		done
		unset IFS
		# What the code means.
		wm=$(warn_meaning "$wl")
		IFS='|'
		set -- $wm
		unset IFS
		for wml in "$@"; do
			wlp=$(fit_px "$F_REG" 27 $((WB_W - 48)) "$wml")
			fb_ltext "$F_REG" "$wlp" "$wy" $((wbl + 24)) "$wml" -O
			wy=$((wy + WB_LINE))
		done
		wy=$((wy + 18))
	done
	[ "$wsrc" = 1 ] && fb_ltext "$F_REG" 24 $((wy - 4)) $((wbl + 24)) "$T_WARNSRC" -O -C GRAY5
	fb_rect $((wbt + wbh - WB_CLOSE)) $((wbl + 16)) $((WB_W - 32)) 2 GRAY9
	fb_ctext "$F_BOLD" 29 $((wbt + wbh - WB_CLOSE + 15)) $((wbl + WB_W / 2)) "$T_CLOSE" -O
	[ "$wp_ref" = noref ] || fb_refresh $((wbt - 12)) "$wbl" "$WB_W" $((wbh + 12))
	return 0
}

# Time since boot in hundredths of a second, and a difference as "1.23" (for the log).
uptime_cs() {
	read ut_v ut_x </proc/uptime 2>/dev/null
	ut_v=${ut_v:-0.00}
	echo "${ut_v%.*}${ut_v#*.}" | sed 's/^0*\([0-9]\)/\1/'
}
secs_since() {
	ss_d=$(($(uptime_cs) - $1))
	echo "$((ss_d / 100)).$((ss_d % 100 / 10))$((ss_d % 10))"
}

# fb_rows TOP HEIGHT (canvas): the whole framebuffer rows under that band, as FR_BS (bytes a
# row), FR_TOP and FR_N, for dd. 1 when the memory layout is not the turned screen's (then the
# whole screen is saved and redrawn as before), or with WARN_FAST=0.
FBSYS=${FBSYS:-/sys/class/graphics/fb0}
fb_rows() {
	[ "${WARN_FAST:-1}" = 1 ] || return 1
	FR_BS=$(cat "$FBSYS/stride" 2>/dev/null)
	fr_bpp=$(cat "$FBSYS/bits_per_pixel" 2>/dev/null)
	fr_pan=$(cat "$FBSYS/pan" 2>/dev/null)
	[ -n "$FR_BS" ] && [ -n "$fr_bpp" ] && [ "$fr_bpp" -ge 8 ] || return 1
	case $fr_pan in "" | *,0) ;; *) return 1 ;; esac
	[ "$FR_BS" -ge $((SCR_W * fr_bpp / 8)) ] || return 1
	fr_t=$1 fr_h=$2
	[ "$fr_t" -lt 0 ] && fr_h=$((fr_h + fr_t)) fr_t=0
	FR_TOP=$(px_y "$fr_t")
	FR_N=$(px_len "$fr_h")
	[ $((FR_TOP + FR_N)) -gt "$SCR_H" ] && FR_N=$((SCR_H - FR_TOP))
	[ "$FR_N" -gt 0 ]
}

# After a full drawing (finish_draw): the bubble is drawn into the framebuffer, its rows are
# kept in $STATE/warnpop.band (where: warnpop.rows), and the screen is put back, all before
# anything shows. A tap on a box then only copies those rows (warn_open).
warn_prepare() {
	rm -f "$STATE/warnpop.band" "$STATE/warnpop.rows"
	[ "${WARNINGS:-1}" = 1 ] && [ -s "$STATE/warnbox" ] || return 0
	wpp_t=$(uptime_cs)
	cat "$FBDEV" >"$STATE/screen.fb" 2>/dev/null || { rm -f "$STATE/screen.fb"; return 0; }
	wpp_ok=""
	if draw_warn_popup noref; then
		set -- $(cat "$STATE/warnpop")
		if fb_rows $(($2 - 12)) $(($4 + 12)) &&
			dd if="$FBDEV" of="$STATE/warnpop.band" bs="$FR_BS" skip="$FR_TOP" count="$FR_N" 2>/dev/null; then
			echo "$FR_BS $FR_TOP $FR_N" >"$STATE/warnpop.rows"
			wpp_ok=1
		fi
	fi
	cat "$STATE/screen.fb" >"$FBDEV" 2>/dev/null
	rm -f "$STATE/screen.fb"
	if [ -n "$wpp_ok" ]; then wpp_note=", rows $FR_TOP+$FR_N"
	else
		rm -f "$STATE/warnpop.band"
		wpp_note=" (not kept: stride=$FR_BS bpp=$fr_bpp pan=$fr_pan view=${SCR_W}x$SCR_H)"
	fi
	log "warn: bubble drawn ahead in $(secs_since "$wpp_t") s$wpp_note"
}

# A tap on a warning box: the rows under the bubble are saved (under.band) and the bubble drawn
# ahead is copied over them; without one, the whole screen is saved and the bubble drawn.
warn_open() {
	wo_t=$(uptime_cs)
	echo "warn $(date +%s)$$" >"$STATE/menu"
	date +%s >"$STATE/warnopen"
	rm -f "$STATE/under.band"
	wo_how=""
	if [ -s "$STATE/warnpop.band" ] && [ ! -f "$STATE/drawing" ]; then
		set -- $(cat "$STATE/warnpop.rows" 2>/dev/null)
		if [ $# = 3 ] && dd if="$FBDEV" of="$STATE/under.band" bs="$1" skip="$2" count="$3" 2>/dev/null &&
			dd if="$STATE/warnpop.band" of="$FBDEV" bs="$1" seek="$2" count="$3" conv=notrunc 2>/dev/null; then
			set -- $(cat "$STATE/warnpop")
			fb_refresh $(($2 - 12)) "$1" "$3" $(($4 + 12))
			wo_how="drawn ahead"
		else
			rm -f "$STATE/under.band"
		fi
	fi
	if [ -z "$wo_how" ]; then
		fb_save
		draw_warn_popup || { rm -f "$STATE/menu"; log "popup: warn, no code on"; return 0; }
		wo_how="drawn now"
	fi
	log "popup: warn open ($wo_how) in $(secs_since "$wo_t") s"
	popup_timer "${WARN_SECONDS:-5}"
}

# Closing the bubble: only its rows go back (under.band), with a flash on that part alone.
warn_close() {
	[ -s "$STATE/under.band" ] && [ ! -f "$STATE/drawing" ] || return 1
	wc_t=$(uptime_cs)
	set -- $(cat "$STATE/warnpop.rows" 2>/dev/null)
	[ $# = 3 ] && dd if="$STATE/under.band" of="$FBDEV" bs="$1" seek="$2" count="$3" conv=notrunc 2>/dev/null || return 1
	rm -f "$STATE/under.band" "$STATE/under.fb"
	set -- $(cat "$STATE/warnpop")
	fbink -q -f -s top="$(px_y $(($2 - 12)))",left="$(px_x "$1")",width="$(px_len "$3")",height="$(px_len $(($4 + 12)))" >/dev/null 2>&1
	log "popup: warn closed in $(secs_since "$wc_t") s"
	# The clock may have changed under it (as fb_restore).
	touch "$STATE/clockdraw"
	kill -USR1 "$main_pid" 2>/dev/null
	return 0
}

# The warning box under a tap (canvas X Y), or nothing.
warn_box_at() {
	[ -f "$STATE/warnbox" ] || return 0
	awk -v x="$1" -v y="$2" '$2 <= x && x < $2 + $4 && $3 <= y && y < $3 + $5 { print $1; exit }' "$STATE/warnbox"
}

light_level_now() {
	lipc-get-prop com.lab126.powerd flIntensity 2>/dev/null
}

# Light pop-up (light button): a small bubble under the button that says the light is set by
# swiping on the left edge, and, over the swipe dots, a bar of 24 steps like the Kobo Libra 2's
# (ui/lumina-bara-p.png / -l.png) with a black arrow at the current step. Closing the pop-up
# puts the dots back.
draw_light_info() {
	lcur=${1:-$(light_level_now)}
	lcur=${lcur:-0}
	if [ "$lcur" = 0 ]; then lname=$T_LIGHTOFF; else lname="$T_LIGHTT $lcur / 24"; fi
	fb_rect $((LP_Y + 14)) $((LP_X + 10)) $((LP_W - 20)) 44 WHITE
	fb_ltext "$F_BOLD" 32 $((LP_Y + 16)) $((LP_X + 22)) "$lname" -O
}

draw_light_popup() {
	fb_image "$DIR/ui/lumina-info.png" "$LP_X" "$LP_Y" "$LP_W" "$LP_H"
	fb_image "$DIR/ui/varf-sus.png" $((LP_X + 222)) $((LP_Y - 12)) 24 14
	lcur=$(light_level_now)
	draw_light_info "$lcur"
	lhp=$(fit_px "$F_REG" 26 $((LP_W - 44)) "$T_LIGHTH2")
	fb_ltext "$F_REG" "$lhp" $((LP_Y + 66)) $((LP_X + 22)) "$T_LIGHTH1" -O
	fb_ltext "$F_REG" "$lhp" $((LP_Y + 100)) $((LP_X + 22)) "$T_LIGHTH2" -O
	fb_refresh $((LP_Y - 12)) "$LP_X" "$LP_W" $((LP_H + 12))
	if [ "$ORIENT" = landscape ]; then sd=l; else sd=p; fi
	fb_rect "$SW_TOP" 0 40 $((SW_BOT - SW_TOP)) WHITE
	fb_image "$DIR/ui/lumina-bara-$sd.png" 0 "$SW_TOP" 40 $((SW_BOT - SW_TOP))
	draw_light_mark "$lcur"
	fb_refresh "$SW_TOP" 0 40 $((SW_BOT - SW_TOP))
}

# Arrow left of the bar at step N (0 = off: under the last step); the bar has 4 px of frame and
# 24 equal steps.
draw_light_mark() {
	lm_h=$(((SW_BOT - SW_TOP - 8) * 100 / 24))
	if [ "${1:-0}" -gt 0 ]; then
		lm_y=$((SW_BOT - 4 - ($1 * 100 - 50) * lm_h / 10000))
	else
		lm_y=$((SW_BOT - 4))
	fi
	fb_rect "$SW_TOP" 0 15 $((SW_BOT - SW_TOP)) WHITE
	fb_image "$DIR/ui/lumina-sageata.png" 1 $((lm_y - 11)) 13 22
}

# During a swipe with the light pop-up open: move the arrow and the step in the bubble.
light_live() {
	[ "$(cut -d' ' -f1 "$STATE/menu" 2>/dev/null)" = light ] || return 0
	draw_light_mark "$1"
	fb_refresh "$SW_TOP" 0 15 $((SW_BOT - SW_TOP))
	draw_light_info "$1"
	fb_refresh $((LP_Y + 14)) $((LP_X + 10)) $((LP_W - 20)) 44
}

# Frontlight presets (automatic light). Level 0 through powerd leaves the LEDs glowing faintly;
# "off" also writes 0 to the lamp driver's own node, which switches them off.
light_set() {
	case $1 in
	0)
		lipc-set-prop com.lab126.powerd flIntensity 0
		for n in /sys/class/backlight/*/brightness /sys/devices/system/fl_tps6116x/fl_tps6116x0/fl_intensity; do
			[ -w "$n" ] && echo 0 >"$n"
		done
		;;
	1)
		# 1 then 0: forces powerd to apply 0 even if it believes 0 is already set.
		lipc-set-prop com.lab126.powerd flIntensity 1
		lipc-set-prop com.lab126.powerd flIntensity 0
		;;
	2) lipc-set-prop com.lab126.powerd flIntensity "$LIGHT_1" ;;
	3) lipc-set-prop com.lab126.powerd flIntensity "$LIGHT_2" ;;
	*) lipc-set-prop com.lab126.powerd flIntensity "$LIGHT_3" ;;
	esac
	echo "$1" >"$STATE/lightidx"
	log "light $1: powerd $(light_level_now), nodes: $(for n in /sys/class/backlight/*/brightness /sys/devices/system/fl_tps6116x/fl_tps6116x0/fl_intensity; do [ -r "$n" ] && printf '%s=%s ' "$n" "$(cat "$n")"; done)"
}

# The screen under a pop-up is copied from the framebuffer before it opens, and copied back
# when it closes: the pop-up goes at once, with a flash against e-ink ghosts. (2.055 redrew the
# whole screen, which took seconds, so taps outside seemed to do nothing.) No copy while the
# main loop is drawing ($STATE/drawing): then closing redraws the screen as before.
FBDEV=${FBDEV:-/dev/fb0}
fb_save() {
	rm -f "$STATE/under.fb"
	[ -f "$STATE/drawing" ] && return 0
	cat "$FBDEV" >"$STATE/under.fb" 2>/dev/null || rm -f "$STATE/under.fb"
}

# Put the saved screen back (1 if there is none), then the clock is brought up to date.
fb_restore() {
	[ -s "$STATE/under.fb" ] && [ ! -f "$STATE/drawing" ] || return 1
	cat "$STATE/under.fb" >"$FBDEV" 2>/dev/null || return 1
	rm -f "$STATE/under.fb"
	fbink -q -f -s >/dev/null 2>&1
	touch "$STATE/clockdraw"
	kill -USR1 "$main_pid" 2>/dev/null
	return 0
}

# open_popup KIND SECONDS: draw the pop-up and close it after SECONDS without a tap (the
# screen is saved before the pressed button is drawn, see touch_watch).
open_popup() {
	op_tok="$1 $(date +%s)$$"
	echo "$op_tok" >"$STATE/menu"
	case $1 in
	main) draw_menu ;;
	warn) draw_warn_popup ;;
	*) draw_light_popup ;;
	esac
	log "popup: $1 open"
	popup_timer "$2"
}

popup_timer() {
	pt_tok=$(cat "$STATE/menu" 2>/dev/null)
	(
		sleep "$1"
		[ "$(cat "$STATE/menu" 2>/dev/null)" = "$pt_tok" ] && close_popup
	) &
}

# The pop-ups cover part of the screen, so closing one redraws it without the pause of a layout
# change, with a flash: without one, e-ink ghosts of the pop-up stayed on the Kindle.
close_popup() {
	cp_kind=$(cut -d' ' -f1 "$STATE/menu" 2>/dev/null)
	rm -f "$STATE/menu"
	[ "$cp_kind" = warn ] && warn_close && return 0
	rm -f "$STATE/under.band"
	fb_restore && return 0
	touch "$STATE/redraw"
	kill -USR1 "$main_pid" 2>/dev/null
}

# Tap outside the open pop-up (☰ menu or light bubble): the ☰ button again is ignored (a second
# tap there while it opened closed it again); the light button again switches the light pop-up
# off; elsewhere it closes, unless CLOSE_OUTSIDE=0.
tap_outside() {
	if on_btn "$1" && [ "$1" = "$B_LIGHT" ]; then
		log "popup: light button again, closed"
		close_popup
	elif on_btn "$1"; then
		log "popup: own button again, kept open"
	elif [ "${CLOSE_OUTSIDE:-1}" = 1 ]; then
		log "popup: tap outside, closed"
		close_popup
	fi
}

# press_btn KIND "X Y": a tapped button turns medium gray at once (ui/btn-KIND-apasat.png), so
# the tap is seen before what it opens is drawn. The next redraw of the screen restores it.
press_btn() {
	set -- "$1" $2
	fb_image "$DIR/ui/btn-$1-apasat.png" "$2" "$3" "$BTN" "$BTN"
	fb_refresh "$3" "$2" "$BTN" "$BTN"
}

# press_row N: row N of the ☰ menu turns medium gray (with its text) when tapped.
press_row() {
	pr_y=$((MENU_Y + $1 * 54 + 3))
	fb_rect "$pr_y" $((MENU_X + 6)) $((MENU_W - 12)) 48 GRAYA
	pr_t=$(menu_labels | cut -d'|' -f$(($1 + 1)))
	fb_ltext "$F_REG" 28 $((MENU_Y + $1 * 54 + 9)) $((MENU_X + 22)) "$pr_t" -O
	fb_refresh "$pr_y" "$MENU_X" "$MENU_W" 48
}

# --- City picker ------------------------------------------------------------
# cities.txt: county|town|latitude|longitude (county "*" = the first favourites). The chosen
# city is kept in city.sel (name|lat|lon) and survives restarts.
CITIES=$DIR/cities.txt
CITY_SEL=$DIR/city.sel
# The favourites row shows the last three cities chosen (name|lat|lon a line, the current
# one first, then the one before it, then the one before that).
RECENT=$DIR/recent.sel

load_city() {
	[ -f "$CITY_SEL" ] || return 0
	IFS='|' read -r c_n c_la c_lo <"$CITY_SEL"
	if [ -n "$c_n" ] && [ -n "$c_la" ] && [ -n "$c_lo" ]; then
		PLACE=$c_n LATITUDE=$c_la LONGITUDE=$c_lo
	fi
}

# First start: the current city, then the "*" lines of cities.txt (no repeats).
recent_init() {
	[ -s "$RECENT" ] && return 0
	{
		echo "$PLACE|$LATITUDE|$LONGITUDE"
		awk -F'|' '/^#/ || NF < 4 { next } $1 == "*" { print $2 "|" $3 "|" $4 }' "$CITIES"
	} | awk -F'|' 'NF >= 3 && $1 != "" && !seen[$1]++' | head -3 >"$RECENT.tmp" && mv "$RECENT.tmp" "$RECENT"
}

# recent_add NAME LAT LON: the city chosen goes first; if it was already in the list it moves
# up instead of being repeated; three are kept.
recent_add() {
	{
		echo "$1|$2|$3"
		[ -f "$RECENT" ] && awk -F'|' -v n="$1" 'NF >= 3 && $1 != n' "$RECENT"
	} | head -3 >"$RECENT.tmp" && mv "$RECENT.tmp" "$RECENT"
}

# The picker is a speech bubble over the screen, like the ☰ menu, pointing at the city button:
# a title row, 8 rows of three names and a nav row. Level 0: the favourites, then the counties
# in two tabs of similar size; level 1: the towns of a county (8 rows a page). The bubble keeps
# its height on every page, so turning a page only redraws the bubble, never the screen under it.
pk_geom() {
	PK_W=678 PK_TH=58 PK_RH=54 PK_NH=62 PK_COLW=218 PK_ROWS=8
	if [ "$ORIENT" = landscape ]; then
		PK_X=306 PK_BOT=668 PK_TIPX=940
	else
		PK_X=40 PK_BOT=932 PK_TIPX=60
	fi
	PK_H=$((PK_TH + PK_ROWS * PK_RH + PK_NH))
	PK_Y=$((PK_BOT - PK_H))
}

# Item list of a level into $STATE/pk_items: S|name|lat|lon picks a city, C|county opens a
# county. Level 0 lists the favourites first.
pk_build() {
	if [ "$1" = 0 ]; then
		recent_init
		awk -F'|' 'NF >= 3 { print "S|" $1 "|" $2 "|" $3 }' "$RECENT"
		awk -F'|' '/^#/ || NF < 4 { next } $1 != "*" && !seen[$1]++ { print "C|" $1 }' "$CITIES"
	else
		awk -F'|' -v c="$2" '/^#/ || NF < 4 { next } $1 == c { print "S|" $2 "|" $3 "|" $4 }' "$CITIES"
	fi >"$STATE/pk_items"
}

# Rows of the current page into $STATE/pk_page (one item per line, in reading order; on level
# 0 the first three are the favourites row) and PK_FAV (1 if row 0 holds the favourites),
# PK_PAGES. Fails when the picker was closed meanwhile.
pk_page() {
	pk_st=$(cat "$STATE/picker" 2>/dev/null)
	[ -n "$pk_st" ] || return 1
	IFS='|'
	set -- $pk_st
	unset IFS
	pk_lvl=$1 pk_cty=$2 pk_page=$3 pk_tok=$4
	if [ "$pk_lvl" = 0 ]; then
		grep '^S|' "$STATE/pk_items" | head -3 >"$STATE/pk_fav"
		grep '^C|' "$STATE/pk_items" >"$STATE/pk_cty"
		nc=$(wc -l <"$STATE/pk_cty")
		half=$(((nc + 1) / 2))
		PK_PAGES=2
		if [ "$pk_page" = 1 ]; then f=$((half + 1)) l=$nc; else f=1 l=$half; fi
		{
			cat "$STATE/pk_fav"
			k=$(wc -l <"$STATE/pk_fav")
			while [ "$k" -lt 3 ]; do echo "-|"; k=$((k + 1)); done
			sed -n "${f},${l}p" "$STATE/pk_cty"
		} >"$STATE/pk_page"
		PK_FAV=1
	else
		n=$(wc -l <"$STATE/pk_items")
		PK_PAGES=$(((n + 23) / 24))
		[ "$PK_PAGES" -lt 1 ] && PK_PAGES=1
		sed -n "$((pk_page * 24 + 1)),$((pk_page * 24 + 24))p" "$STATE/pk_items" >"$STATE/pk_page"
		PK_FAV=0
	fi
}

# Labels measured in one pass (one awk for all of them): lines "FONT|PX|MAXW|CX|TOP|H|TEXT" on
# stdin; each TEXT shrinks until it fits MAXW and is centred on CX (CX "L<x>": left edge at x)
# and in the TOP..TOP+H band.
ctext_rows() {
	awk -F'|' -v reg="${F_REG%.ttf}.wid" -v bold="${F_BOLD%.ttf}.wid" '
		# Keys are the font letter (r, b) followed by the character.
		function load(f, k,  l, sp, key) {
			while ((getline l < f) > 0) { sp = index(l, " "); key = k substr(l, sp + 1); w[key] = substr(l, 1, sp - 1) + 0 }
		}
		function width(k, px, s,  n, i, c, t) {
			n = length(s); t = 0
			for (i = 1; i <= n; ) {
				c = k substr(s, i, 3); if (c in w) { t += w[c]; i += 3; continue }
				c = k substr(s, i, 2); if (c in w) { t += w[c]; i += 2; continue }
				c = k substr(s, i, 1); t += (c in w) ? w[c] : 1100; i++
			}
			return int(t * px / 2288 + 0.5)
		}
		BEGIN { load(reg, "r"); load(bold, "b") }
		{
			k = (index($1, "Bold") > 0) ? "b" : "r"
			px = $2 + 0
			while (px > 14 && width(k, px, $7) > $3 + 0) px = int(px * 92 / 100)
			left = (substr($4, 1, 1) == "L") ? substr($4, 2) + 0 : $4 - int(width(k, px, $7) / 2)
			printf "%s|%d|%d|%d|%s\n", $1, px, left, $5 + int(($6 - px) / 2), $7
		}'
}

# Draw what ctext_rows printed (FONT|PX|LEFT|TOP|TEXT a line).
ctext_draw() {
	while IFS='|' read -r cd_f cd_p cd_l cd_t cd_s; do
		fb_ltext "$cd_f" "$cd_p" "$cd_t" "$cd_l" "$cd_s" -O
	done
}

# Draw the bubble over the screen and refresh it. The county and town rows come from
# ui/loc/<md5 of their names>.png (made by tools/make_ui.py from cities.txt); a page whose names
# changed since (cities.txt edited) is drawn name by name.
draw_picker() {
	pk_geom
	pk_page || return 0
	fb_image "$DIR/ui/loc-$PK_ROWS.png" "$PK_X" "$PK_Y" "$PK_W" "$PK_H"
	fb_image "$DIR/ui/varf-jos.png" "$PK_TIPX" $((PK_BOT - 2)) 24 14
	if [ "$pk_lvl" = 0 ]; then title="$T_PICK"; else title="$pk_cty · $T_PICKTOWN"; fi
	[ "$PK_PAGES" -gt 1 ] && title="$title · $((pk_page + 1))/$PK_PAGES"
	ny=$((PK_Y + PK_H - PK_NH))
	pk_nav
	sw=$((PK_W / 3))
	r0=$((PK_Y + PK_TH))
	sed -n "$((PK_FAV * 3 + 1)),\$p" "$STATE/pk_page" >"$STATE/pk_rest"
	nrest=$(wc -l <"$STATE/pk_rest")
	img=$DIR/ui/loc/$(cut -d'|' -f2 "$STATE/pk_rest" | md5sum 2>/dev/null | cut -c1-32).png
	[ "$nrest" -gt 0 ] && [ -f "$img" ] || img=""
	if [ -n "$img" ]; then
		fb_image "$img" $((PK_X + 12)) $((r0 + PK_FAV * PK_RH - 1)) 654 $((((nrest + 2) / 3) * PK_RH))
	fi
	# Row lines (only the favourites row, or every row when there is no image) and the line
	# above the nav row.
	if [ "$PK_FAV" = 1 ]; then fb_rect $((r0 - 1)) $((PK_X + 12)) $((PK_W - 24)) 2 GRAY9; fi
	if [ -z "$img" ]; then
		i=0
		while [ "$i" -lt "$nrest" ]; do
			fb_rect $((r0 + (PK_FAV + i / 3) * PK_RH - 1)) $((PK_X + 12)) $((PK_W - 24)) 2 GRAY9
			i=$((i + 3))
		done
	fi
	fb_rect $((ny - 1)) $((PK_X + 12)) $((PK_W - 24)) 2 GRAY9
	# All the texts: title, favourites (bold), names without an image, nav row.
	{
		echo "$F_BOLD|30|$((PK_W - 44))|L$((PK_X + 22))|$((PK_Y + 14))|30|$title"
		i=0
		while IFS='|' read -r typ name rest; do
			r=$((i / 3)) c=$((i % 3))
			if [ "$typ" != - ] && { [ "$r" -lt "$PK_FAV" ] || [ -z "$img" ]; }; then
				if [ "$r" -lt "$PK_FAV" ]; then lf=$F_BOLD; else lf=$F_REG; fi
				echo "$lf|27|$((PK_COLW - 12))|$((PK_X + 12 + c * PK_COLW + PK_COLW / 2))|$((r0 + r * PK_RH))|$PK_RH|$name"
			fi
			i=$((i + 1))
		done <"$STATE/pk_page"
		k=0
		for lab in "$PK_PREV" "$T_CLOSE" "$PK_NEXT"; do
			[ -n "$lab" ] && echo "$F_BOLD|26|$((sw - 16))|$((PK_X + k * sw + sw / 2))|$((ny - 2))|$PK_NH|$lab"
			k=$((k + 1))
		done
	} | ctext_rows >"$STATE/pk_text"
	ctext_draw <"$STATE/pk_text"
	fb_refresh "$PK_Y" "$PK_X" "$PK_W" $((PK_H + 14))
}

# Labels of the nav row for the current page (empty = no button).
pk_nav() {
	PK_PREV="" PK_NEXT=""
	if [ "$pk_lvl" = 1 ] || [ "$pk_page" -gt 0 ]; then PK_PREV=$T_BACK; fi
	[ "$pk_page" -lt $((PK_PAGES - 1)) ] && PK_NEXT=$T_NEXT
}

# picker_open LEVEL COUNTY PAGE: draw the bubble (in the touch process: taps that come while
# it is being drawn are not read, so a second tap cannot close it half drawn).
picker_open() {
	rm -f "$STATE/menu"
	tok=$(date +%s)
	echo "$1|$2|$3|$tok" >"$STATE/picker"
	pk_build "$1" "$2"
	log "picker: open level $1${2:+ ($2)} page $3"
	draw_picker
	# Idle timeout: the bubble closes after 60 s without a tap.
	(
		sleep 60
		[ "$(cut -d'|' -f4 "$STATE/picker" 2>/dev/null)" = "$tok" ] && close_picker timeout
	) &
}

# Closing redraws the whole screen with a flash (against e-ink ghosting).
close_picker() {
	rm -f "$STATE/picker"
	log "picker: close${1:+ ($1)}"
	# A city chosen redraws everything (new forecast); otherwise the saved screen goes back.
	if [ "$1" = chosen ]; then rm -f "$STATE/under.fb"; else fb_restore && return 0; fi
	touch "$STATE/redraw"
	kill -USR1 "$main_pid" 2>/dev/null
}

# press_cell TOP LEFT WIDTH HEIGHT FONT PX TEXT: a tapped cell turns medium gray (with its
# text) at once, before what it does is drawn.
press_cell() {
	fb_rect "$1" "$2" "$3" "$4" GRAYA
	echo "$5|$6|$(($3 - 8))|$(($2 + $3 / 2))|$1|$4|$7" | ctext_rows | ctext_draw
	fb_refresh "$1" "$2" "$3" "$4"
}

# Tap in the picker (canvas $1 $2); outside the bubble closes it, except on the city button
# (a second tap there while the bubble opens did close it in 2.052).
picker_tap() {
	pk_geom
	pk_page || return 0
	tx=$(($1 - PK_X)) ty=$(($2 - PK_Y))
	if [ "$tx" -lt 0 ] || [ "$tx" -ge "$PK_W" ] || [ "$ty" -lt 0 ] || [ "$ty" -ge "$PK_H" ]; then
		if on_btn "$B_CITY"; then
			log "picker: city button again, kept open"
		elif [ "${CLOSE_OUTSIDE:-1}" = 1 ]; then
			close_picker outside
		fi
		return 0
	fi
	if [ "$ty" -ge $((PK_H - PK_NH)) ]; then
		k=$((tx * 3 / PK_W))
		pk_nav
		sw=$((PK_W / 3))
		case $k in 0) lab=$PK_PREV ;; 1) lab=$T_CLOSE ;; *) lab=$PK_NEXT ;; esac
		[ -n "$lab" ] || return 0
		press_cell $((PK_Y + PK_H - PK_NH + 4)) $((PK_X + k * sw + 10)) $((sw - 20)) $((PK_NH - 12)) "$F_BOLD" 26 "$lab"
		case $k in
		0)
			if [ "$pk_page" -gt 0 ]; then picker_open "$pk_lvl" "$pk_cty" $((pk_page - 1))
			else picker_open 0 "" 0; fi
			;;
		1) close_picker ;;
		*) picker_open "$pk_lvl" "$pk_cty" $((pk_page + 1)) ;;
		esac
		return 0
	fi
	[ "$ty" -ge "$PK_TH" ] || return 0
	r=$(((ty - PK_TH) / PK_RH))
	c=$(((tx - 12) / PK_COLW))
	[ "$c" -lt 0 ] && c=0
	[ "$c" -gt 2 ] && c=2
	line=$(sed -n "$((r * 3 + c + 1))p" "$STATE/pk_page")
	typ=${line%%|*}
	case $typ in S | C) ;; *) return 0 ;; esac
	if [ "$r" -lt "$PK_FAV" ]; then pf=$F_BOLD; else pf=$F_REG; fi
	pn=${line#?|}
	press_cell $((PK_Y + PK_TH + r * PK_RH + 3)) $((PK_X + 14 + c * PK_COLW)) $((PK_COLW - 4)) $((PK_RH - 6)) "$pf" 27 "${pn%%|*}"
	case $typ in
	S)
		IFS='|'
		set -- $line
		unset IFS
		a=$2 b=$3 c=$4
		printf '%s|%s|%s\n' "$a" "$b" "$c" >"$CITY_SEL"
		recent_add "$a" "$b" "$c"
		log "city: $a $b $c"
		touch "$STATE/refetch"
		close_picker chosen
		;;
	C) picker_open 1 "${line#C|}" 0 ;;
	esac
}

# --- Kindle UI control ------------------------------------------------------

ui_off() {
	lipc-set-prop com.lab126.powerd preventScreenSaver 1
	# Hide the system status bar (pillow): it reappears over the dashboard otherwise.
	lipc-set-prop com.lab126.pillow disableEnablePillow disable >/dev/null 2>&1
	stop framework >/dev/null 2>&1
	# Give the framework a moment to release the screen.
	sleep 3
	lipc-set-prop com.lab126.pillow disableEnablePillow disable >/dev/null 2>&1
}

# Rotate the framebuffer: 0 upright, 1 clockwise, 2 upside down, 3 counter-clockwise.
set_rota() {
	echo "$1" >"$STATE/rota"
	rota_node=/sys/class/graphics/fb0/rotate
	if [ -w "$rota_node" ]; then
		echo "$1" >"$rota_node"
	elif command -v fbdepth >/dev/null 2>&1; then
		fbdepth -r "$1" >/dev/null 2>&1
	else
		log "rotation: no way to rotate the framebuffer"
		return 1
	fi
}

ui_on() {
	[ -n "$NATIVE_ROTA" ] && set_rota "$NATIVE_ROTA"
	fbink -q -c -m -M -t regular="$F_MED",px=36 "$T_RETURN" >/dev/null 2>&1
	lipc-set-prop com.lab126.powerd preventScreenSaver 0
	lipc-set-prop com.lab126.pillow disableEnablePillow enable >/dev/null 2>&1
	start framework >/dev/null 2>&1
}

# Touch input device (the Paperwhite 1 has a single one, "cyttsp", which is also what the
# framework reads); falls back to event0.
touch_device() {
	dev=$(awk '
		/^N: Name=/ { name = tolower($0) }
		/^H: Handlers=/ && name ~ /cyttsp|touch|zforce/ {
			if (match($0, /event[0-9]+/)) { print substr($0, RSTART, RLENGTH); exit }
		}' /proc/bus/input/devices 2>/dev/null)
	echo "/dev/input/${dev:-event0}"
}

# Position of the first touch in the 8 raw input events in $1 ("x y", empty if none).
# Events are 16 bytes (32-bit ARM). tr keeps NUL and the record separator out of awk's way;
# the awk turns bytes into numbers.
touch_xy() {
	LC_ALL=C tr '\000\377\005' '\377\376\006' <"$1" | LC_ALL=C awk -v 'RS=\005' '
		function b(p,  r) { r = o[substr($0, p, 1)]; return (r == 255) ? 0 : r }
		BEGIN { for (n = 1; n < 256; n++) o[sprintf("%c", n)] = n }
		{
			for (i = 0; i + 16 <= length($0); i += 16) {
				t = b(i + 9) + 256 * b(i + 10); c = b(i + 11) + 256 * b(i + 12); v = b(i + 13) + 256 * b(i + 14)
				if (t == 3 && c == 53) x = v
				if (t == 3 && c == 54) y = v
				if (t == 1 && c == 330 && v == 1) d = 1
			}
		}
		END { if (d && x != "" && y != "") print x, y }'
}

# Last raw position and whether the finger was lifted, from the raw input events in $1:
# "x y lifted". x and y keep the values $2 and $3 until the events give new ones.
touch_track() {
	if [ ! -f "$1" ]; then
		echo "$2 $3 0"
		return 0
	fi
	LC_ALL=C tr '\000\377\005' '\377\376\006' <"$1" 2>/dev/null | LC_ALL=C awk -v 'RS=\005' -v x="$2" -v y="$3" '
		function b(p,  r) { r = o[substr($0, p, 1)]; return (r == 255) ? 0 : r }
		BEGIN { for (n = 1; n < 256; n++) o[sprintf("%c", n)] = n; up = 0 }
		{
			for (i = 0; i + 16 <= length($0); i += 16) {
				t = b(i + 9) + 256 * b(i + 10); c = b(i + 11) + 256 * b(i + 12); v = b(i + 13) + 256 * b(i + 14)
				if (t == 3 && c == 53) x = v
				if (t == 3 && c == 54) y = v
				if (t == 1 && c == 330 && v == 0) up = 1
			}
		}
		END { print x, y, up }'
}

# Raw panel position -> screen position (sets tx ty): d = quarter turns from the native
# rotation (0 as is, 2 mirrored, 1 and 3 swap axes).
map_xy() {
	case $d in
	0) tx=$1 ty=$2 ;;
	1) tx=$2 ty=$((SCR_H - $1)) ;;
	2) tx=$((SCR_W - $1)) ty=$((SCR_H - $2)) ;;
	*) tx=$((SCR_W - $2)) ty=$1 ;;
	esac
}

# Light swipe on the left edge, like a Kobo: the light follows the finger, up brightens and
# down dims to off. The zone's full height spans the whole range (0-24). The rest of the
# gesture is read in the background while the light is set every ~0.15 s.
# light_swipe RAW_X RAW_Y
light_swipe() {
	sx=$1 sy=$2
	map_xy "$sx" "$sy"
	y0=$ty
	l0=$(light_level_now)
	l0=${l0:-0}
	span=$(px_len $((SW_BOT - SW_TOP)))
	gf=$STATE/swipe.bin
	rm -f "$gf"
	dd if="$tdev" bs=16 count=4000 of="$gf" >/dev/null 2>&1 &
	ddp=$!
	lv=$l0 moved=0 n=0
	while [ "$n" -lt 50 ]; do
		usleep 150000 2>/dev/null || sleep 1
		n=$((n + 1))
		set -- $(touch_track "$gf" "$sx" "$sy")
		[ $# = 3 ] || continue
		sx=$1 sy=$2
		map_xy "$1" "$2"
		dy=$((y0 - ty))
		if [ "$moved" = 0 ] && [ "$dy" -lt 20 ] && [ "$dy" -gt -20 ]; then
			[ "$3" = 1 ] && break
			continue
		fi
		moved=1
		nl=$((l0 + dy * 24 / span))
		[ "$nl" -lt 0 ] && nl=0
		[ "$nl" -gt 24 ] && nl=24
		if [ "$nl" != "$lv" ]; then
			lv=$nl
			if [ "$lv" = 0 ]; then
				lipc-set-prop com.lab126.powerd flIntensity 0
				for n0 in /sys/class/backlight/*/brightness /sys/devices/system/fl_tps6116x/fl_tps6116x0/fl_intensity; do
					[ -w "$n0" ] && echo 0 >"$n0"
				done
			else
				lipc-set-prop com.lab126.powerd flIntensity "$lv"
			fi
			light_live "$lv"
		fi
		[ "$3" = 1 ] && break
	done
	kill "$ddp" 2>/dev/null
	if [ "$moved" = 1 ]; then
		# The light panel then shows the step itself, or the preset it matches.
		rm -f "$STATE/lightidx"
		log "light swipe: $l0 -> $lv"
	fi
}

# Tap (canvas cx cy) on a 64 px button at "X Y" (with a small margin)? A button near an edge
# of the screen reaches that edge: taps at the very bottom (y 752 in landscape) were lost.
on_btn() {
	set -- $1
	ob_l=$(($1 - 8)) ob_r=$(($1 + BTN + 8)) ob_t=$(($2 - 8)) ob_b=$(($2 + BTN + 8))
	[ "$1" -le 48 ] && ob_l=-100
	[ $((CW - $1 - BTN)) -le 48 ] && ob_r=$((CW + 100))
	[ "$2" -le 48 ] && ob_t=-100
	[ $((CH - $2 - BTN)) -le 48 ] && ob_b=$((CH + 100))
	[ "$cx" -ge "$ob_l" ] && [ "$cx" -lt "$ob_r" ] && [ "$cy" -ge "$ob_t" ] && [ "$cy" -lt "$ob_b" ]
}

# Ask the main loop for a full redraw (after a setting changed).
want_redraw() {
	touch "$STATE/redraw"
	kill -USR1 "$main_pid" 2>/dev/null
}

# Row N tapped in the menu (see menu_ids for what is on it).
menu_action() {
	rm -f "$STATE/menu" "$STATE/under.fb"
	ma_id=$(menu_ids | cut -d' ' -f$(($1 + 1)))
	log "menu: $(menu_labels | cut -d'|' -f$(($1 + 1))) ($ma_id)"
	menu_used "$ma_id"
	case $ma_id in
	f)
		# Flip 180 degrees: portrait native/upside down, landscape 0/2.
		if [ "$ORIENT" = landscape ]; then
			if [ "${rota:-0}" = "$LANDSCAPE_ROTA" ]; then nr=$(((LANDSCAPE_ROTA + 2) % 4)); else nr=$LANDSCAPE_ROTA; fi
		elif [ "${rota:-$NATIVE_ROTA}" = "$NATIVE_ROTA" ]; then
			nr=$(((NATIVE_ROTA + 2) % 4))
		else
			nr=$NATIVE_ROTA
		fi
		set_rota "$nr"
		want_redraw
		;;
	v)
		if [ "$(cat "$LAYOUT_FILE" 2>/dev/null)" = weather ]; then nl=simple; else nl=weather; fi
		echo "$nl" >"$STATE/layoutreq"
		echo "$nl" >"$LAYOUT_FILE"
		want_redraw
		;;
	o)
		if [ "$ORIENT" = landscape ]; then
			echo portrait >"$STATE/orient"
			set_rota "$NATIVE_ROTA"
		else
			echo landscape >"$STATE/orient"
			set_rota "$LANDSCAPE_ROTA"
		fi
		want_redraw
		;;
	r)
		# Weather refresh: the main loop shows "se actualizează…", fetches and redraws.
		touch "$STATE/fetchnow"
		kill -USR1 "$main_pid" 2>/dev/null
		;;
	t)
		if [ "$UNIT_T" = F ]; then echo C >"$DIR/temp.sel"; else echo F >"$DIR/temp.sel"; fi
		want_redraw
		;;
	c)
		if [ "$CLK12" = 1 ]; then echo 24 >"$DIR/clock.sel"; else echo 12 >"$DIR/clock.sel"; fi
		want_redraw
		;;
	p)
		# Protecție 80% on or off; applied at once (charging back on when turned off).
		if [ "$(cat "$PROTECT_SEL" 2>/dev/null)" = 0 ]; then echo 1 >"$PROTECT_SEL"; else echo 0 >"$PROTECT_SEL"; fi
		charge_guard force
		want_redraw
		;;
	*)
		if [ "$UI_LANG" = en ]; then echo ro >"$LANG_SEL"; else echo en >"$LANG_SEL"; fi
		want_redraw
		;;
	esac
}

# Touch: the panel does not follow the screen rotation, so raw coordinates are mapped to the
# current screen (d = quarter turns from the native rotation: 0 as is, 2 mirrored, 1 and 3 swap
# axes), then to canvas units. Each loop opens the device afresh, so the rest of a tap's events
# are dropped while sleeping.
touch_watch() {
	tdev=$(touch_device)
	tf=$STATE/touch.bin
	while :; do
		dd if="$tdev" bs=16 count=8 of="$tf" >/dev/null 2>&1
		xy=$(touch_xy "$tf")
		if [ -n "$xy" ]; then
			set -- $xy
			rx=$1 ry=$2
			ORIENT=$(cat "$STATE/orient" 2>/dev/null)
			LAYOUT=$(cat "$LAYOUT_FILE" 2>/dev/null)
			rota=$(cat "$STATE/rota" 2>/dev/null)
			layout_init
			load_lang
			d=$(((${rota:-$NATIVE_ROTA} - NATIVE_ROTA + 4) % 4))
			map_xy "$rx" "$ry"
			cx=$(((tx - OX) * 1000 / S))
			cy=$(((ty - OY) * 1000 / S))
			popup=$(cut -d' ' -f1 "$STATE/menu" 2>/dev/null)
			log "tap $rx,$ry -> $cx,$cy ($ORIENT, rotation ${rota:-?}${popup:+, $popup open})"
			tq=$(cat "$STATE/refreshing" 2>/dev/null)
			if [ -n "$tq" ] && [ $(($(date +%s) - tq)) -le "${TAP_QUIET:-2}" ]; then
				log "tap: ignored, screen refresh"
			elif [ "$cy" -lt "${TOP_EDGE:-34}" ] && [ -z "$popup" ] && [ ! -f "$STATE/picker" ]; then
				# False taps also hug the top edge (y 19-31 in the log), even at night; real
				# taps on the buttons there (✕, light) land lower, at y 40-50.
				log "tap: ignored, top edge"
			elif [ -f "$STATE/picker" ]; then
				picker_tap "$cx" "$cy"
			elif [ "$popup" = main ]; then
				if [ "$cx" -ge "$MENU_X" ] && [ "$cx" -lt $((MENU_X + MENU_W)) ] && [ "$cy" -ge "$MENU_Y" ] && [ "$cy" -lt $((MENU_Y + MENU_H)) ]; then
					mr=$(((cy - MENU_Y) / 54))
					press_row "$mr"
					menu_action "$mr"
				else
					tap_outside "$B_MENU"
				fi
			elif [ "$popup" = light ]; then
				if [ "$cx" -lt "${SWIPE_W:-60}" ] && [ "$cy" -ge "$SW_TOP" ] && [ "$cy" -lt "$SW_BOT" ]; then
					# Swipe on the bar: the arrow follows; the pop-up stays LIGHT_SECONDS more.
					# A new token first, so the running timer cannot close it mid-swipe
					# (2.06 closed it during a long swipe).
					echo "light swipe$$" >"$STATE/menu"
					light_swipe "$rx" "$ry"
					if [ -f "$STATE/menu" ]; then
						echo "light $(date +%s)$$" >"$STATE/menu"
						popup_timer "${LIGHT_SECONDS:-10}"
					fi
				elif [ "$cx" -ge "$LP_X" ] && [ "$cx" -lt $((LP_X + LP_W)) ] && [ "$cy" -ge "$LP_Y" ] && [ "$cy" -lt $((LP_Y + LP_H)) ]; then
					: # on the bubble: nothing to do there
				else
					tap_outside "$B_LIGHT"
				fi
			elif [ "$popup" = warn ]; then
				set -- $(cat "$STATE/warnpop" 2>/dev/null) 0 0 0 0
				if [ "$cx" -ge "$1" ] && [ "$cx" -lt $(($1 + $3)) ] && [ "$cy" -ge "$2" ] && [ "$cy" -lt $(($2 + $4)) ]; then
					# Close row: closes; the rest of the bubble: nothing.
					if [ "$cy" -ge $(($2 + $4 - WB_CLOSE)) ]; then
						log "popup: warn, Close"
						close_popup
					fi
				elif [ $(($(date +%s) - $(cat "$STATE/warnopen" 2>/dev/null || echo 0))) -lt "${WARN_KEEP_SECONDS:-5}" ]; then
					# Not in the first seconds: the bubble is read first (2.064).
					log "popup: warn, tap outside in the first ${WARN_KEEP_SECONDS:-5} s, kept"
				else
					tap_outside "$B_MENU"
				fi
			elif [ -n "$(warn_box_at "$cx" "$cy")" ]; then
				warn_open
			elif on_btn "$B_MENU"; then
				fb_save
				press_btn menu "$B_MENU"
				open_popup main "${MENU_SECONDS:-15}"
			elif on_btn "$B_LIGHT"; then
				fb_save
				press_btn light "$B_LIGHT"
				open_popup light "${LIGHT_SECONDS:-10}"
			elif on_btn "$B_EXIT"; then
				press_btn exit "$B_EXIT"
				kill -TERM "$main_pid" 2>/dev/null
				return 0
			elif on_btn "$B_CITY"; then
				fb_save
				press_btn city "$B_CITY"
				picker_open 0 "" 0
			elif [ "${LIGHT_SWIPE:-1}" = 1 ] && [ "$cx" -lt "${SWIPE_W:-60}" ] &&
				[ "$cy" -ge "$SW_TOP" ] && [ "$cy" -lt "$SW_BOT" ]; then
				light_swipe "$rx" "$ry"
			fi
		fi
		# A short pause drops the rest of this tap's events; taps during it are lost, so it
		# is kept short (2.055 waited 1 s).
		usleep 300000 2>/dev/null || sleep 1
	done
}

# Automatic frontlight (AUTO_LIGHT=1). Applied only when the period changes, so a manual pick
# from the light panel stays until the next change. Night (NIGHT_START to NIGHT_END): off.
# From sunset to night: EVENING_LIGHT (Mediu), or off while the battery is under BATT_LOW %
# and not charging. Daytime and before sunrise: left as it is.
# The light's "night": from NIGHT_START to today's sunrise (W_SUNRISE; without it NIGHT_END).
light_night() {
	nh=$(date +%H)
	nh=${nh#0}
	[ "${nh:-0}" -ge "${NIGHT_START:-23}" ] && return 0
	if [ -n "$W_SUNRISE" ]; then
		nm=$(date +%H%M | sed 's/^0*//')
		sr=$(echo "$W_SUNRISE" | tr -d ':' | sed 's/^0*//')
		[ "${nm:-0}" -lt "${sr:-0}" ]
	else
		[ "$nh" -lt "${NIGHT_END:-6}" ]
	fi
}

auto_light() {
	[ "${AUTO_LIGHT:-1}" = 1 ] || return 0
	if light_night; then
		al=night
	elif after_sunset; then
		al=evening
	else
		al=day
	fi
	# Paused by the low battery (battery_light): off until the charger is back.
	[ -f "$LIGHT_PAUSE" ] && al=paused
	[ "$al" = "$LAST_AUTO" ] && return 0
	prev_auto=$LAST_AUTO
	LAST_AUTO=$al
	log "auto light: $al"
	case $al in
	paused) light_set 0 ;;
	# 2.069: from NIGHT_START the light goes down to Minim (1), it does not go out.
	night) light_set "${NIGHT_LIGHT:-1}" ;;
	evening) light_set "${EVENING_LIGHT:-3}" ;;
	# At sunrise (any season) the light goes out; not at the start of the app (a light set by hand stays).
	day) [ -n "$prev_auto" ] && light_set 0 ;;
	esac
	return 0
}

# Low battery (2.069). BATT_LOW % or less with the charger away for UNPLUG_SECS (the extension
# cord's socket cuts the current for a few seconds at a time, so "unplugged" must last): a big
# plug icon covers the boxes (draw_lowbatt) instead of the light blinking. At LIGHT_OFF_AT % or
# less the light goes off (paused, kept in $LIGHT_PAUSE, on the Kindle's storage). When the
# charger is back the icon goes and the light comes back by the time of day (auto_light).
LIGHT_PAUSE=$DIR/light.pause
LOW_CHANGED=0
# The moment the charger was last seen ("connected", or powerd says charging).
plug_track() {
	pt_c=$(cat "$CHG_CONN" 2>/dev/null)
	if [ "$pt_c" = 1 ] || [ "${ST_CHG_RAW:-$ST_CHG}" = 1 ]; then date +%s >"$STATE/plugged_at"; fi
}
battery_light() {
	[ -n "$ST_LVL" ] || return 0
	plug_track
	bl_pa=$(cat "$STATE/plugged_at" 2>/dev/null)
	bl_away=$(($(date +%s) - ${bl_pa:-0}))
	LOWB=0
	if [ "$bl_away" -ge "${UNPLUG_SECS:-120}" ]; then
		# Once shown, the icon stays until the charger is back (the level may wobble).
		if [ "$ST_LVL" -le "${BATT_LOW:-25}" ] || [ -f "$STATE/lowbatt" ]; then LOWB=1; fi
	fi
	if [ "$LOWB" = 1 ] && [ ! -f "$STATE/lowbatt" ]; then
		touch "$STATE/lowbatt"
		LOW_CHANGED=1
		log "battery: $ST_LVL%, charger away $bl_away s: plug icon on"
	elif [ "$LOWB" = 0 ] && [ -f "$STATE/lowbatt" ]; then
		rm -f "$STATE/lowbatt"
		LOW_CHANGED=1
		log "battery: $ST_LVL%, charger back: plug icon off"
	fi
	if [ "$LOWB" = 1 ]; then
		if [ "${LIGHT_OFF_AT:-21}" -gt 0 ] && [ "$ST_LVL" -le "${LIGHT_OFF_AT:-21}" ] && [ ! -f "$LIGHT_PAUSE" ]; then
			touch "$LIGHT_PAUSE"
			log "battery light: $ST_LVL%: light off until the charger is back"
			light_set 0
		fi
	elif [ -f "$LIGHT_PAUSE" ]; then
		rm -f "$LIGHT_PAUSE"
		LAST_AUTO=""
		log "battery light: charger back, light follows the time of day"
	fi
	return 0
}

# The icon appeared or went: draw the whole screen again (not under a pop-up).
low_redraw() {
	[ "$LOW_CHANGED" = 1 ] || return 0
	LOW_CHANGED=0
	[ -f "$STATE/picker" ] || [ -f "$STATE/menu" ] || draw 0
}

# The big grey plug over the boxes: landscape the right column, portrait "Azi pe scurt" and the
# days (ui/stecher-l.png 200x380, stecher-p.png 160x300: grey with a black outline, transparent
# around it). What is under it is not faded.
draw_lowbatt() {
	[ -f "$STATE/lowbatt" ] || return 0
	if [ "$ORIENT" = landscape ]; then fb_image "$DIR/ui/stecher-l.png" 651 217 200 380
	else fb_image "$DIR/ui/stecher-p.png" 299 596 160 300; fi
}

# After today's sunset (W_SUNSET from the forecast; without it, the "night" flag after noon).
after_sunset() {
	nm=$(date +%H%M | sed 's/^0*//')
	if [ -n "$W_SUNSET" ]; then
		ss=$(echo "$W_SUNSET" | tr -d ':' | sed 's/^0*//')
		[ "${nm:-0}" -ge "${ss:-0}" ]
	else
		[ "$W_IS_DAY" = 0 ] && [ "${nm:-0}" -ge 1200 ]
	fi
}

# --- Protecție 80% (2.066) ----------------------------------------------------
# Battery care while the Kindle is left on the charger. At CHARGE_LIMIT % (plugged in) charging
# is switched off through the charger driver (aplite_charger, Paperwhite 1); the Kindle then
# runs from its battery (about 65 mA) and at CHARGE_RESUME % charging is switched on again. The
# status bar says "Protecție 80%" meanwhile (powerd does not notice and still says charging).
# Charging is always switched back on when the charger is unplugged, when the protection is
# turned off and when the app stops. Idea from Charge Limit 1.1.0 (a Kindle/Kobo package that
# does not run on the PW1); this is a shell-only rewrite for the PW1's own driver.
# protectie.sel: 0 = off (KUAL: "Protecție 80%"); full.sel: charge to 100% once, until the
# charger is next unplugged (KUAL: "Încarcă o dată la 100%").
CHG_SW=/sys/devices/platform/aplite_charger.0/charging
CHG_CONN=/sys/devices/platform/aplite_charger.0/connected
CHG_CAP=/sys/devices/system/yoshi_battery/yoshi_battery0/battery_capacity
PROTECT_SEL=$DIR/protectie.sel
FULL_SEL=$DIR/full.sel

# charge_set 0|1 WHY: write the charger switch and log it (with what reads back).
# The protection decisions are logged once per CHG_LOG_SECS (300 s) at most, with a count of the
# ones left out: the socket's on/off cycle made 12,700 lines in two days (2.069).
CL_LAST=0 CL_SKIP=0
charge_log() {
	cl_now=$(date +%s)
	if [ $((cl_now - CL_LAST)) -ge "${CHG_LOG_SECS:-300}" ]; then
		[ "$CL_SKIP" -gt 0 ] && log "charge: $CL_SKIP more changes since the last line (not logged one by one)"
		CL_SKIP=0 CL_LAST=$cl_now
		log "$1"
	else
		CL_SKIP=$((CL_SKIP + 1))
	fi
}
charge_set() {
	# Only written when the value differs (2.070).
	[ "$(cat "$CHG_SW" 2>/dev/null)" = "$1" ] || echo "$1" >"$CHG_SW" 2>/dev/null
	charge_log "charge: $2, switch $1 (reads $(cat "$CHG_SW" 2>/dev/null)), battery ${cg_cap:-?}%"
}

# Give charging back to the driver if the protection had stopped it.
charge_release() {
	[ -f "$STATE/protect" ] || return 0
	rm -f "$STATE/protect"
	[ -w "$CHG_SW" ] && charge_set 1 "$1"
}

# 2.070. The PW1's driver sets the switch to 1 (charging) by itself every time the charger is
# connected, and back to 0 when it is not (measured 12.12.2026: the socket connects for 2-12 s
# and cuts for 2-8 s, all day; a 1 written while unplugged is lost). So the switch must be put to
# 0 again after each connection, or the battery charges in those seconds (it climbed from 80% to
# 100% on 12.12 as the old code only did it a moment later). The decision itself uses the
# battery level only, with a hysteresis (CHARGE_LIMIT stop, CHARGE_RESUME start); the "connected"
# signal no longer switches anything. A charger counts as away only after UNPLUG_SECS in a row.
#   - at or over the limit: switch 0 at once (not held back by CHG_MIN_SWITCH_SECS);
#   - between the limit and the resume level, protection on: if the driver put the switch back
#     to 1, it is written 0 again (a "driver return", counted apart, not logged one by one);
#   - at or under the resume level: charging back on, checked every CHG_CHECK_SECS (300 s) and
#     at least CHG_MIN_SWITCH_SECS (900 s) after the last switch the app made;
#   - charge_guard force (the menu turns the protection on or off): at once.
# Counters (checks, switches made by the app, driver returns) go to the log once a day.
CG_N=0 CG_M=0 CG_K=0 CG_DAY="" CG_CHECK_AT=0

charge_day() {
	cy_today=$(date +%Y-%m-%d)
	if [ -n "$CG_DAY" ] && [ "$CG_DAY" != "$cy_today" ]; then
		log "charge: azi $CG_N verificări, $CG_M comutări, $CG_K reveniri ale driverului ($CG_DAY)"
		CG_N=0 CG_M=0 CG_K=0
	fi
	CG_DAY=$cy_today
}

charge_guard() {
	[ -w "$CHG_SW" ] || return 0
	cg_force=$1
	cg_now=$(date +%s)
	[ -n "$cg_force" ] || charge_day
	cg_conn=$(cat "$CHG_CONN" 2>/dev/null)
	cg_on=$(cat "$CHG_SW" 2>/dev/null)
	cg_cap=$(cat "$CHG_CAP" 2>/dev/null)
	cg_cap=${cg_cap%%%*}
	case $cg_cap in '' | *[!0-9]*) cg_cap=$ST_LVL ;; esac
	case $cg_cap in '' | *[!0-9]*) return 0 ;; esac
	cg_lim=${CHARGE_LIMIT:-80}
	cg_res=${CHARGE_RESUME:-75}
	# The charger counts as away only after UNPLUG_SECS without it (the socket cuts the current
	# for a few seconds at a time). Then charging is given back, and a full charge once ends.
	plug_track
	cg_pa=$(cat "$STATE/plugged_at" 2>/dev/null)
	if [ $((cg_now - ${cg_pa:-0})) -ge "${UNPLUG_SECS:-120}" ]; then
		charge_release "unplugged"
		if [ -f "$STATE/fullplugged" ]; then
			rm -f "$STATE/fullplugged" "$FULL_SEL"
			log "charge: unplugged after a full charge, protection back"
		fi
		return 0
	fi
	if [ "$cg_lim" -le 0 ] || [ "$cg_lim" -ge 100 ] || [ "$(cat "$PROTECT_SEL" 2>/dev/null)" = 0 ]; then
		charge_release "protection off"
		return 0
	fi
	if [ -f "$FULL_SEL" ]; then
		touch "$STATE/fullplugged"
		charge_release "full charge once"
		return 0
	fi
	# The decision after the battery level is made every CHG_CHECK_SECS (300 s), or at once.
	cg_due=0
	if [ -n "$cg_force" ] || [ $((cg_now - CG_CHECK_AT)) -ge "${CHG_CHECK_SECS:-300}" ]; then
		cg_due=1
		CG_CHECK_AT=$cg_now
		CG_N=$((CG_N + 1))
	fi
	if [ "$cg_cap" -ge "$cg_lim" ]; then
		if [ ! -f "$STATE/protect" ]; then
			touch "$STATE/protect"
			echo "$cg_now" >"$STATE/cg_sw_at"
			CG_M=$((CG_M + 1))
			charge_set 0 "at the limit (${cg_lim}%)"
		elif [ "$cg_on" = 1 ]; then
			# The driver switched charging back on (a new connection): off again, at once.
			echo 0 >"$CHG_SW" 2>/dev/null
			CG_K=$((CG_K + 1))
		fi
	elif [ -f "$STATE/protect" ]; then
		if [ "$cg_cap" -le "$cg_res" ]; then
			if [ "$cg_due" = 1 ]; then
				cg_last=$(cat "$STATE/cg_sw_at" 2>/dev/null)
				if [ -n "$cg_force" ] || [ $((cg_now - ${cg_last:-0})) -ge "${CHG_MIN_SWITCH_SECS:-900}" ]; then
					echo "$cg_now" >"$STATE/cg_sw_at"
					CG_M=$((CG_M + 1))
					charge_release "down to ${cg_res}%"
				fi
			fi
		elif [ "$cg_on" = 1 ]; then
			# Between the two levels: keep it off until CHARGE_RESUME.
			echo 0 >"$CHG_SW" 2>/dev/null
			CG_K=$((CG_K + 1))
		fi
	fi
}

# --- Main loop -------------------------------------------------------------

run() {
	mkdir -p "$STATE"
	if is_running; then
		echo "already running (pid $(cat "$PIDFILE"))"
		return 1
	fi
	echo $$ >"$PIDFILE"
	echo "$LAYOUT" >"$LAYOUT_FILE"
	trim_log
	log "start v$VERSION ($LAYOUT layout, $ORIENT)"

	WATCH_PID=""
	EVENT_PID=""
	SLEEP_PID=""
	trap 'shutdown' TERM INT HUP
	# Power events (charger plugged/unplugged, battery level) redraw the status bar now
	# rather than at the next minute tick.
	trap ':' USR1

	NATIVE_ROTA=$(cat /sys/class/graphics/fb0/rotate 2>/dev/null)
	# Left over from an app that did not stop cleanly: charging back on first.
	charge_release "left over at start"
	rm -f "$STATE/fullplugged"
	rm -f "$STATE/redraw" "$STATE/softdraw" "$STATE/fetchnow" "$STATE/layoutreq" "$STATE/lightidx" "$STATE/picker" "$STATE/refetch" "$STATE/menu" "$STATE/fetching" "$STATE/drawing" "$STATE/under.fb" "$STATE/clockdraw" "$STATE/menuorder" "$STATE/wifirestart" "$STATE/lowbatt" "$STATE/chg_shown" "$STATE/chg_raw" "$STATE/chg_since" "$STATE/cg_sw_at"
	load_city
	recent_init
	echo "$NATIVE_ROTA" >"$STATE/rota"
	ui_off
	if [ "$ORIENT" = landscape ]; then
		set_rota "$LANDSCAPE_ROTA"
		sleep 2
	fi
	layout_init
	if [ "$ORIENT" = landscape ] && [ "$SCR_W" -lt "$SCR_H" ]; then
		log "landscape: screen is still ${SCR_W}x${SCR_H} after rotating; using portrait"
		set_rota "$NATIVE_ROTA"
		ORIENT=portrait
		layout_init
	fi
	echo "$ORIENT" >"$STATE/orient"
	log "screen ${SCR_W}x${SCR_H}, scale $S/1000, rotate $(cat /sys/class/graphics/fb0/rotate 2>&1)"
	log "curl: $(curl -V 2>&1 | head -n 1)"
	log "light: powerd $(light_level_now) nodes: $(ls -d /sys/class/backlight/* /sys/devices/system/fl_* 2>&1 | tr '\n' ' ')"
	log "services: $(initctl list 2>/dev/null | grep -i -e pillow -e gui -e framework | tr '\n' ';')"

	# Touch buttons, menu, light panel and swipe: see touch_watch.
	main_pid=$$
	touch_watch &
	WATCH_PID=$!

	# powerd broadcasts charging, notCharging, USBPlugin, USBUnplug and battLevelChanged;
	# on any of them, poke the main loop to re-read the status.
	(
		lipc-wait-event -m com.lab126.powerd '*' 2>/dev/null |
			while read -r _; do kill -USR1 "$main_pid" 2>/dev/null || break; done
	) &
	EVENT_PID=$!

	last_fetch=0
	next_warn=0 # warnings and air: after the first weather (see extras_round)
	next_pollen=0
	warn_fail=0
	last_ntp=0
	last_wifi=0
	fail_n=0
	net_fail=0
	next_fetch=0
	LAST_AUTO=""
	first=1
	LAST_SIG="" LAST_FLASH=0 LAST_BOX=""
	last_day=""
	while :; do
		set -- $(date '+%s %M %j')
		now=$1 min=${2#0} today=$3

		# Full redraw (with flash) at start and every FULL_REFRESH_MINUTES; full redraw
		# for the new date after midnight; otherwise only the clock and changed status bar.
		# An open pop-up is not drawn over: only the clock (the city picker: nothing), and the
		# date change waits until it closes.
		if [ -f "$STATE/picker" ]; then
			today=$last_day
		elif [ -f "$STATE/menu" ]; then
			draw_partial
			today=$last_day
		elif [ "$first" = 1 ]; then
			draw 1
		elif [ $((min % FULL_REFRESH_MINUTES)) -eq 0 ]; then
			# 2.069: the flashing full redraw only when something on the screen changed
			# (or every GHOST_HOURS); the clock and status texts are redrawn anyway.
			# The rotating box still turns every quarter of an hour, refreshing only itself.
			if screen_changed; then draw 1
			elif box_changed; then draw_box
			else draw_partial; fi
		elif [ "$today" != "$last_day" ]; then
			draw 0
		else
			draw_partial
		fi
		# A new day: the oldest day leaves the log (see trim_log).
		[ -n "$last_day" ] && [ "$today" != "$last_day" ] && trim_log
		last_day=$today
		first=0

		# The weather is due (or a retry, see fetch_round). With no network the rounds are
		# spaced out, so nothing is tried (or logged) every minute any more.
		if [ "$now" -ge "$next_fetch" ]; then
			# A new forecast with the same values on the screen: no redraw (the "updated"
			# time is a status text, redrawn on its own).
			fetch_round && redraw_after_fetch
		fi

		charge_guard
		battery_light
		low_redraw
		[ -f "$STATE/picker" ] || auto_light

		if [ $((now - last_ntp)) -ge 3600 ] && [ "$net_fail" = 0 ]; then
			if ntpdate "$NTP_SERVER" >/dev/null 2>&1; then
				log "ntp: synced with $NTP_SERVER"
				last_ntp=$now
			else
				log "ntp: sync with $NTP_SERVER failed"
				last_ntp=$((now - 3000)) # retry in ~10 minutes
			fi
		fi

		sec=$(date +%S)
		sec=${sec#0}
		tick_end=$(($(date +%s) + 60 - ${sec:-0}))
		# One-second steps until the next minute: a tap sets the redraw flag and signals
		# USR1 (which cuts the step short), and the flag is also polled, so a signal that
		# arrives while the loop is busy drawing is not lost.
		while [ "$(date +%s)" -lt "$tick_end" ]; do
			sleep 1 &
			SLEEP_PID=$!
			wait "$SLEEP_PID"
			wrc=$?
			if [ -f "$STATE/redraw" ]; then
				rm -f "$STATE/redraw"
				if [ -f "$STATE/layoutreq" ]; then
					LAYOUT=$(cat "$STATE/layoutreq")
					rm -f "$STATE/layoutreq"
					echo "$LAYOUT" >"$LAYOUT_FILE"
				fi
				ORIENT=$(cat "$STATE/orient" 2>/dev/null)
				load_lang
				if [ -f "$STATE/refetch" ]; then
					# New city: drop the old forecast and fetch the new one.
					rm -f "$STATE/refetch" "$WEATHER_ENV" "$WARN_ENV" "$POLLEN_ENV"
					load_city
					fbink -q -c -m -M -t regular="$F_MED",px=36 "$T_LOADING" >/dev/null 2>&1
					fail_n=0 net_fail=0
					fetch_round all
				fi
				sleep 1
				layout_init
				draw 1
			elif [ -f "$STATE/fetchnow" ]; then
				rm -f "$STATE/fetchnow"
				log "weather: manual refresh"
				# Close the menu and say "se actualizează…" where the update time goes.
				touch "$STATE/fetching"
				[ -f "$STATE/picker" ] || draw 1
				# A manual refresh starts the retries over (a Wi-Fi restart included, if
				# the last one was over 2 minutes ago).
				fail_n=3 net_fail=0
				[ $(($(date +%s) - last_wifi)) -ge 120 ] && last_wifi=0
				fetch_round all
				rm -f "$STATE/fetching"
				[ -f "$STATE/picker" ] || draw 0
			elif [ "$(date +%s)" -ge "$next_fetch" ]; then
				# The weather (or a retry, 15 s apart) is due within this minute. 2.070: the
				# weather only, drawn at once without a flash unless it changed what the
				# screen shows; the warnings follow (extras_round, next second).
				fetch_round && redraw_after_fetch
			elif extras_due; then
				extras_round
			elif [ -f "$STATE/clockdraw" ]; then
				# A pop-up closed and the screen under it came back: the clock may be old.
				rm -f "$STATE/clockdraw"
				[ -f "$STATE/picker" ] || [ -f "$STATE/menu" ] || draw_partial
			elif [ -f "$STATE/softdraw" ]; then
				rm -f "$STATE/softdraw"
				[ -f "$STATE/picker" ] || draw 0
			elif [ "$wrc" -gt 128 ] && [ ! -f "$STATE/picker" ]; then
				# A power event (plugged, unplugged, level): the protection first.
				charge_guard
				battery_light
				low_redraw
				refresh_status
			fi
		done
	done
}

shutdown() {
	trap '' TERM INT HUP
	log "stop"
	# Charging is never left off after the app.
	[ -n "$CG_DAY" ] && log "charge: azi $CG_N verificări, $CG_M comutări, $CG_K reveniri ale driverului ($CG_DAY, până la oprire)"
	charge_release "app stops"
	# Children: the minute sleep, the power-button watcher (plus its dd) and the powerd
	# event watcher (plus its lipc-wait-event). When started via setsid we lead our own
	# process group: signal all of it (TERM is ignored here now, so this process survives).
	if [ "$(cut -d' ' -f5 /proc/$$/stat)" = "$$" ]; then
		kill -TERM -$$ 2>/dev/null
	else
		[ -n "$WATCH_PID" ] && pkill -P "$WATCH_PID" 2>/dev/null
		[ -n "$EVENT_PID" ] && pkill -P "$EVENT_PID" 2>/dev/null
		pkill -P $$ 2>/dev/null
	fi
	rm -f "$PIDFILE"
	ui_on
	exit 0
}

# Orientation argument: portrait (default) or landscape.
orient_arg() {
	case "${1:-portrait}" in
	landscape) echo landscape ;;
	*) echo portrait ;;
	esac
}

# Layout argument for start/run: simple (default) or weather (5 days). The names of the old
# layouts without buttons (simplistic, forecast) map to these.
layout_arg() {
	case "${1:-simple}" in
	simple | simplistic) echo simple ;;
	weather | forecast) echo weather ;;
	*)
		echo "unknown layout '$1' (use simple or weather)" >&2
		exit 2
		;;
	esac
}

# Up to v2.051 this was extensions/rekindle (with bin/rekindle.sh). On the first start of the
# renamed app: stop the old one if it still runs, and take over its choices (city, °C/°F,
# 12/24h, language). The old folder can then be deleted.
OLD_DIR=/mnt/us/extensions/rekindle
migrate_old() {
	[ -d "$OLD_DIR" ] || return 0
	if [ -f /tmp/rekindle/pid ] && kill -0 "$(cat /tmp/rekindle/pid)" 2>/dev/null; then
		"$OLD_DIR/bin/rekindle.sh" stop >/dev/null 2>&1
		sleep 3
	fi
	for f in city.sel temp.sel clock.sel lang.sel; do
		if [ -f "$OLD_DIR/$f" ] && [ ! -f "$DIR/$f" ]; then
			cp "$OLD_DIR/$f" "$DIR/$f" && log "migrate: $f from $OLD_DIR"
		fi
	done
}

case "$1" in
start)
	layout=$(layout_arg "$2") || exit 2
	if is_running; then
		echo "meteoalarmkindle already running"
		exit 0
	fi
	mkdir -p "$STATE"
	migrate_old
	# The log keeps 5 days (see trim_log).
	trim_log
	setsid "$0" run "$layout" "$(orient_arg "$3")" >>"$LOG" 2>&1 </dev/null &
	;;
protect)
	# KUAL: turn the protection on or off (for the next start; the app runs full screen).
	if [ "$(cat "$PROTECT_SEL" 2>/dev/null)" = 0 ]; then
		echo 1 >"$PROTECT_SEL"
		pmsg="Protectie ${CHARGE_LIMIT:-80}%: PORNITA"
	else
		echo 0 >"$PROTECT_SEL"
		pmsg="Protectie ${CHARGE_LIMIT:-80}%: OPRITA"
		mkdir -p "$STATE"
		charge_release "protection off (KUAL)"
	fi
	fbink -q -m -y -5 "$pmsg" >/dev/null 2>&1 || eips 1 1 "$pmsg" >/dev/null 2>&1
	;;
full)
	# KUAL: charge to 100% once, until the charger is next unplugged.
	touch "$FULL_SEL"
	mkdir -p "$STATE"
	charge_release "full charge once (KUAL)"
	fbink -q -m -y -5 "Incarca o data la 100%" >/dev/null 2>&1 || eips 1 1 "Incarca o data la 100%" >/dev/null 2>&1
	;;
stop)
	if is_running; then
		kill -TERM "$(cat "$PIDFILE")"
	else
		echo "meteoalarmkindle not running"
	fi
	;;
status)
	if is_running; then
		echo "running (pid $(cat "$PIDFILE"), $(cat "$LAYOUT_FILE" 2>/dev/null) layout)"
	else
		echo "stopped"
	fi
	[ -f "$WEATHER_ENV" ] && cat "$WEATHER_ENV"
	;;
run)
	LAYOUT=$(layout_arg "$2") || exit 2
	ORIENT=$(orient_arg "$3")
	run
	;;
fetch)
	fetch_weather && cat "$WEATHER_ENV"
	;;
fetchmet)
	# The fallback forecast (MET Norway) once, for testing.
	fetch_met && cat "$WEATHER_ENV"
	;;
fetchwarn)
	# The warnings once, for testing.
	mkdir -p "$STATE"
	load_city
	fetch_warnings && cat "$WARN_ENV"
	;;
preview)
	# Draw one screen from the saved data and exit (for testing): preview LAYOUT ORIENT [menu|light|pick|pick2|pick:COUNTY]
	LAYOUT=$(layout_arg "$2") || exit 2
	ORIENT=$(orient_arg "$3")
	mkdir -p "$STATE"
	load_city
	recent_init
	layout_init
	draw 1
	case $4 in
	menu) draw_menu ;;
	light) draw_light_popup ;;
	warn | warn2)
		draw_warn_popup
		;;
	warnopen)
		# As a tap on a box: the bubble drawn ahead is copied to the screen; it closes by
		# itself after WARN_SECONDS (for testing the quick way).
		warn_open
		;;
	pick | pick:* | pick2)
		# pick = counties (pick2: second tab), pick:COUNTY = that county's towns.
		case $4 in
		pick) pk_l=0 pk_c="" pk_p=0 ;;
		pick2) pk_l=0 pk_c="" pk_p=1 ;;
		*) pk_l=1 pk_c=${4#pick:} pk_p=0 ;;
		esac
		echo "$pk_l|$pk_c|$pk_p|0" >"$STATE/picker"
		pk_build "$pk_l" "$pk_c"
		draw_picker
		fbink -q -s >/dev/null 2>&1
		rm -f "$STATE/picker"
		;;
	esac
	;;
*)
	echo "usage: $0 start [simple|weather] [portrait|landscape]|stop|status|run [...]|fetch|preview [...]|protect|full" >&2
	exit 2
	;;
esac