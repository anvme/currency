#!/usr/bin/env bash
# Fetches fiat and crypto rates and writes them to latest.json in the current directory.
# On any failure latest.json is left exactly as it was.
set -euo pipefail
export LC_ALL=C

readonly OUTPUT="latest.json"
SYMBOLS="$(dirname -- "${BASH_SOURCE[0]}")/../symbols.json"
readonly SYMBOLS

readonly ECB_URL="https://www.ecb.europa.eu/stats/eurofxref/eurofxref-daily.xml"
readonly CBR_URL="https://www.cbr.ru/scripts/XML_daily_eng.asp"
readonly CBR_MIRROR_URL="https://www.cbr-xml-daily.ru/daily_json.js" # unofficial copy
readonly NBU_URL="https://bank.gov.ua/NBUStatService/v1/statdirectory/exchange?json"
readonly TREASURY_URL="https://api.fiscaldata.treasury.gov/services/api/fiscal_service/v1/accounting/od/rates_of_exchange?fields=country_currency_desc,exchange_rate,effective_date&sort=-effective_date&page%5Bsize%5D=400"
readonly JUPITER_URL="https://lite-api.jup.ag/price/v3?ids=So11111111111111111111111111111111111111112,cbbtcf3aa214zXHbiAZQwf4122FBYbraNdFqgw4iMij,7vfCXTUXx5WJV5JADk17DUJ4ksgau7utNKj4b963voxs"
readonly BINANCE_URL="https://data-api.binance.vision/api/v3/ticker/price?symbols=%5B%22SOLUSDT%22,%22BTCUSDT%22,%22ETHUSDT%22%5D"
readonly COINGECKO_URL="https://api.coingecko.com/api/v3/simple/price?ids=solana,bitcoin,ethereum&vs_currencies=usd"
readonly KRAKEN_URL="https://api.kraken.com/0/public/Ticker?pair=SOLUSD,XBTUSD,ETHUSD"

# Tried in order when a site can't be reached through the system DNS. Each uses a
# different network. None needs DNS itself: the address is a plain IP, or a hostname
# with its fixed IP after it.
readonly DOH_RESOLVERS=(
  "https://1.1.1.1/dns-query"                                        # Cloudflare
  "https://8.8.8.8/dns-query"                                        # Google
  "https://9.9.9.9/dns-query"                                        # Quad9
  "https://208.67.222.222/dns-query"                                 # OpenDNS (Cisco)
  "https://ordns.he.net/dns-query 74.82.42.42"                       # Hurricane Electric
  "https://130.59.31.248/dns-query"                                  # Switch (Swiss universities)
  "https://wikimedia-dns.org/dns-query 185.71.138.138"               # Wikimedia
  "https://private.canadianshield.cira.ca/dns-query 149.112.121.10"  # CIRA (Canada), unfiltered
)

# Fiat that ECB does not publish, taken from the central banks of Ukraine and Russia.
# The values are the country names in the US Treasury data used to check the rates.
readonly OTHER_FIAT='{
  "RUB": "Russia", "UAH": "Ukraine", "AED": "United Arab Emirates", "AMD": "Armenia",
  "AZN": "Azerbaijan", "BDT": "Bangladesh", "BHD": "Bahrain", "BOB": "Bolivia",
  "BYN": "Belarus", "DZD": "Algeria", "EGP": "Egypt", "ETB": "Ethiopia",
  "GEL": "Georgia", "KGS": "Kyrgyzstan", "KZT": "Kazakhstan", "LBP": "Lebanon",
  "MDL": "Moldova", "MNT": "Mongolia", "NGN": "Nigeria", "OMR": "Oman",
  "QAR": "Qatar", "RSD": "Serbia", "SAR": "Saudi Arabia", "TJS": "Tajikistan",
  "TMT": "Turkmenistan", "TND": "Tunisia", "UZS": "Uzbekistan", "VND": "Vietnam"
}'

readonly MAX_SERVER_ERRORS=3   # give up on a site after this many failed answers
readonly MAX_DIVERGENCE=0.05  # sources must agree within 5%
readonly MAX_TREASURY_DIVERGENCE=0.25 # quarterly data, so only catch rates that are clearly wrong
readonly MIN_FIAT_RATES=20    # fewer than this means a broken ECB response
readonly MAX_FIAT_AGE_DAYS=10 # oldest saved fiat rates we may reuse

# Banks may publish the next working day early, but a date further ahead is an error.
# shellcheck disable=SC2016  # $days is a jq variable
readonly JQ_IS_RECENT='def is_recent: (now - (strptime("%Y-%m-%d") | mktime)) / 86400 | . <= $days and . >= -4;'

info() { printf '%s\n' "$*"; }
warn() { printf 'WARN: %s\n' "$*" >&2; }
die() {
  printf 'ERROR: %s\n' "$*" >&2
  exit 1
}

# fetch URL FILE: every attempt finds the server through a different DNS: the
# system one, then each DNS-over-HTTPS resolver. That covers a DNS that is down
# and one that still returns an outdated IP, and is a plain retry otherwise.
fetch() {
  local -r url="$1" file="$2"
  local resolver doh_url ip host result code=0 answers=0
  local -a args

  for resolver in "" "${DOH_RESOLVERS[@]}"; do
    args=(-sSf --connect-timeout 5 --max-time 10 -o "$file" -w '%{time_appconnect}')
    read -r doh_url ip <<<"$resolver" || true
    if [[ -n "$doh_url" ]]; then args+=(--doh-url "$doh_url"); fi
    if [[ -n "$ip" ]]; then
      host="${doh_url#https://}"
      args+=(--resolve "${host%%/*}:443:$ip")
    fi

    code=0
    result=$(curl "${args[@]}" "$url") || code=$?
    if [[ "$code" == 0 ]]; then return 0; fi
    warn "attempt via ${doh_url:-system DNS} failed (curl $code): ${url%%\?*}"

    # A non-zero TLS time means a server with a valid certificate answered, so
    # the problem is probably the server. Don't keep asking it.
    if [[ ! "$result" =~ ^0([.,]0+)?$ ]]; then
      answers=$((answers + 1))
      if ((answers == MAX_SERVER_ERRORS)); then break; fi
      sleep 1
    fi
  done
  return "$code"
}

# --- Fiat -------------------------------------------------------------------

# parse_ecb FILE: prints {"fiatDate":...,"rates":{...}} with USD as the base.
parse_ecb() {
  local -r file="$1"
  local date pairs rates

  date=$(grep -oE "time='[0-9]{4}-[0-9]{2}-[0-9]{2}'" "$file" | cut -d"'" -f2) || return 1
  pairs=$(grep -oE "currency='[A-Z]{3}' rate='[0-9]+(\.[0-9]+)?'" "$file") || return 1

  # ECB quotes against EUR, so divide everything by the USD rate.
  rates=$(awk -F"'" '
    { code[NR] = $2; rate[NR] = $4; if ($4 <= 0) bad = 1; if ($2 == "USD") usd = $4 }
    END {
      if (bad || !usd) exit 1
      printf "{\"EUR\":%.4f", 1 / usd
      for (i = 1; i <= NR; i++) printf ",\"%s\":%.4f", code[i], rate[i] / usd
      print "}"
    }' <<<"$pairs") || return 1

  jq -cne --arg date "$date" --argjson rates "$rates" --argjson min "$MIN_FIAT_RATES" '
    if ($rates | length) >= $min then {fiatDate: $date, rates: $rates} else empty end'
}

# newer_saved_fiat FIAT_JSON: prints the saved fiat rates if they are newer than these.
# An outdated server or cache may still return old data.
newer_saved_fiat() {
  saved_fiat | jq -ce --argjson new "$1" 'select(.fiatDate > $new.fiatDate)'
}

# Prints the fiat part of the existing output, if it is complete and recent.
saved_fiat() {
  [[ -s "$OUTPUT" ]] || return 1
  jq -ce --argjson min "$MIN_FIAT_RATES" --argjson days "$MAX_FIAT_AGE_DAYS" --argjson other "$OTHER_FIAT" "$JQ_IS_RECENT"'
    {fiatDate, rates: (.rates | delpaths($other + {SOL: 1, BTC: 1, ETH: 1} | keys | map([.])))}
    | select((.rates | length) >= $min)
    | select(.fiatDate | is_recent)
  ' "$OUTPUT" 2>/dev/null
}

# --- Other fiat: central banks of Ukraine and Russia --------------------------
# Each parser prints {"date":...,"quotes":{"USD":n,...}}: the price of one unit
# of every currency in that bank's own currency.

parse_cbr() {
  local -r file="$1"
  local xml date quotes
  xml=$(tr -d '\r\n' <"$file")

  [[ "$xml" =~ \<ValCurs\ Date=\"([0-9]{2})\.([0-9]{2})\.([0-9]{4})\" ]] || return 1
  date="${BASH_REMATCH[3]}-${BASH_REMATCH[2]}-${BASH_REMATCH[1]}"

  # Values use a decimal comma and are given per <Nominal> units.
  quotes=$(grep -aoE '<CharCode>[A-Z]{3}</CharCode><Nominal>[0-9]+</Nominal><Name>[^<]*</Name><Value>[0-9]+,[0-9]+</Value>' <<<"$xml" |
    awk -F'[<>]' '{ sub(",", ".", $15); print $3, $7, $15 }') || return 1

  jq -cRne --arg date "$date" '
    {date: $date, quotes: ([inputs | split(" ") | {(.[0]): ((.[2] | tonumber) / (.[1] | tonumber))}] | add)}
  ' <<<"$quotes"
}

parse_cbr_mirror() {
  jq -ce '{date: .Date[:10], quotes: (.Valute | map_values(.Value / .Nominal))}' "$1" 2>/dev/null
}

parse_nbu() {
  jq -ce '{
    date: (.[0].exchangedate | capture("^(?<d>[0-9]{2})\\.(?<m>[0-9]{2})\\.(?<y>[0-9]{4})$") | "\(.y)-\(.m)-\(.d)"),
    quotes: (map({(.cc): .rate}) | add)
  }' "$1" 2>/dev/null
}

# to_usd OWN_CODE: turns a parser's output into {"date":...,"rates":{...}}, units per 1 USD.
to_usd() {
  jq -ce --arg own "$1" '
    select(.date | test("^[0-9]{4}-[0-9]{2}-[0-9]{2}$"))
    | select(.quotes.USD > 0)
    | .quotes.USD as $usd
    | {date, rates: (.quotes + {($own): 1} | map_values(select(type == "number" and . > 0) | $usd / .))}
  ' 2>/dev/null
}

# Both collectors leave their file empty when the bank has no usable data.
collect_cbr() {
  local -r file="$workdir/cbr.json"
  : >"$file"
  if fetch "$CBR_URL" "$workdir/cbr.raw" && parse_cbr "$workdir/cbr.raw" | to_usd RUB >"$file"; then
    info "  ✓ cbr"
  elif fetch "$CBR_MIRROR_URL" "$workdir/cbr-mirror.raw" && parse_cbr_mirror "$workdir/cbr-mirror.raw" | to_usd RUB >"$file"; then
    warn "cbr: not usable, using its mirror"
  else
    warn "cbr: no usable rates"
  fi
}

collect_nbu() {
  local -r file="$workdir/nbu.json"
  : >"$file"
  if fetch "$NBU_URL" "$workdir/nbu.raw" && parse_nbu "$workdir/nbu.raw" | to_usd UAH >"$file"; then
    info "  ✓ nbu"
  else
    warn "nbu: no usable rates"
  fi
}

# Prints the other fiat rates of the existing output, or null if missing or too old.
saved_other_fiat() {
  jq -ce --argjson days "$MAX_FIAT_AGE_DAYS" "$JQ_IS_RECENT"'
    select(.otherFiatDate | is_recent) | {date: .otherFiatDate, rates}
  ' "$OUTPUT" 2>/dev/null || echo null
}

# Saves the newest US Treasury rate of each currency as {"RUB":n,...}. They are
# quarterly, so they only serve as a check and are never published.
collect_treasury() {
  local -r file="$workdir/treasury.json"
  : >"$file"
  if fetch "$TREASURY_URL" "$workdir/treasury.raw" && jq -ce --argjson other "$OTHER_FIAT" '
    .data as $rows
    | $other
    | map_values(. as $country
        | [$rows[] | select(.country_currency_desc | startswith($country + "-"))]
        | max_by(.effective_date) | .exchange_rate | tonumber? // empty | select(. > 0))
    | select(length > 0)
  ' "$workdir/treasury.raw" >"$file" 2>/dev/null; then
    info "  ✓ treasury"
  else
    warn "treasury: no usable data, other fiat rates are not checked against it"
  fi
}

# merge_other_fiat: prints {"date":...,"rates":{...},"warnings":[...]}.
# Per currency: Ukraine first, then Russia, then the saved rate. A bank's rate is
# ignored if it is older than the saved one or far from the Treasury's. If the banks disagree, neither is trusted.
# The date is the oldest one among the rates used.
merge_other_fiat() {
  jq -cn --slurpfile nbu "$workdir/nbu.json" --slurpfile cbr "$workdir/cbr.json" \
    --slurpfile treasury "$workdir/treasury.json" --argjson saved "$(saved_other_fiat)" \
    --argjson other "$OTHER_FIAT" --argjson max_div "$MAX_DIVERGENCE" \
    --argjson max_treasury_div "$MAX_TREASURY_DIVERGENCE" '
    def pick($code): select(.rates[$code] != null) | {$code, date, rate: .rates[$code]};
    def differ($a; $b; $limit): ([$a, $b] | max) > ([$a, $b] | min) * (1 + $limit);
    def warning($status; $text): map(select(.status == $status) | .code) | select(. != []) | "\($text): \(join(" "))";

    [ $other | keys_unsorted[] as $code
      | $treasury[0][$code] as $reference
      | [($nbu[], $cbr[]) | pick($code)
          | select($saved.rates[$code] == null or .date >= $saved.date)] as $found
      | ($found | map(select($reference == null or (differ(.rate; $reference; $max_treasury_div) | not)))) as $good
      | {checked: ($treasury == [] or $reference != null), rejected: ($good != $found)}
        + if ($good | length) == 2 and differ($good[0].rate; $good[1].rate; $max_div)
          then ($saved | pick($code) // {$code}) + {status: "conflict"}
          elif $good != [] then $good[0] + {status: "new"}
          else ($saved | pick($code) | . + {status: "saved"}) // {$code, status: "missing"}
          end
    ]
    | {
        date: (map(.date // empty) | min),
        rates: (map(select(.rate) | {(.code): (.rate * 10000 | round / 10000)}) | add // {}),
        warnings: [
          (map(select(.rejected) | .code) | select(. != []) | "bank rate too far from the US Treasury, ignored: \(join(" "))"),
          (map(select(.checked | not) | .code) | select(. != []) | "no US Treasury rate to check: \(join(" "))"),
          warning("conflict"; "nbu and cbr disagree, new rate not used"),
          warning("saved"; "no new rate, keeping the saved one"),
          warning("missing"; "no usable rate, left out")
        ]
      }'
}

# --- Crypto -----------------------------------------------------------------

# collect_prices NAME URL FILTER: saves {"SOL":n,"BTC":n,"ETH":n} to NAME.prices.
# A broken source only leaves that file empty, so the others still count.
collect_prices() {
  local -r name="$1" url="$2" filter="$3"
  local -r raw="$workdir/$name.raw" prices="$workdir/$name.prices"

  : >"$prices"
  if fetch "$url" "$raw" && jq -ce "$filter"' | map_values(tonumber? // empty | select(. > 0 and . < 1e9))
      | select(length > 0)' "$raw" >"$prices" 2>/dev/null; then
    info "  ✓ $name"
  else
    warn "$name: no usable prices"
  fi
}

# --- Output -----------------------------------------------------------------

# Prints {"USD":"$",...}, or {} if the file is unusable: rates matter more than symbols.
load_symbols() {
  jq -ce 'map_values(.symbol | strings)' "$SYMBOLS" 2>/dev/null || {
    warn "symbols: $SYMBOLS is not usable, leaving symbols out"
    echo '{}'
  }
}

# build_output FIAT_JSON OTHER_FIAT_JSON SYMBOLS_JSON PRICES_FILE...
build_output() {
  local -r fiat="$1" other="$2" symbols="$3"
  shift 3
  jq -cs --argjson fiat "$fiat" --argjson other "$other" --argjson symbols "$symbols" --argjson max_div "$MAX_DIVERGENCE" '
    def median: sort | (.[(length - 1) / 2 | floor] + .[length / 2 | floor]) / 2;

    . as $sources |

    # Median of the largest group of sources that agree. The group needs at
    # least 2 sources and more than half of those that answered.
    def price($coin):
      [$sources[] | .[$coin] // empty] as $all
      | ([$all[] as $low | [$all[] | select(. >= $low and . <= $low * (1 + $max_div))]]
          | max_by(length) // []) as $group
      | if ($group | length) >= 2 and ($group | length) * 2 > ($all | length)
        then $group | median * 100 | round / 100
        else error("\($coin): sources do not agree: \($all)")
        end;

    {
      updated: (now | strftime("%Y-%m-%dT%H:%M:%S.000Z")),
      base: "USD",
      fiatDate: $fiat.fiatDate
    }
    + (if $other.date then {otherFiatDate: $other.date} else {} end)
    + {rates: ($fiat.rates
        + $other.rates
        + {SOL: price("SOL"), BTC: price("BTC"), ETH: price("ETH")})}
    | (.rates | with_entries(.value = $symbols[.key] | select(.value))) as $used
    | if $used != {} then . + {symbols: $used} else . end' "$@"
}

main() {
  local cmd fiat saved other ecb_pid
  for cmd in curl jq awk; do
    command -v "$cmd" >/dev/null || die "missing required command: $cmd"
  done

  # Next to the output, so the final mv is an atomic rename.
  workdir=$(mktemp -d "$PWD/.update-rates.XXXXXX")
  trap 'rm -rf "$workdir"' EXIT

  info "Fetching rates..."
  fetch "$ECB_URL" "$workdir/ecb.xml" &
  ecb_pid=$!
  collect_cbr &
  collect_nbu &
  collect_treasury &
  collect_prices jupiter "$JUPITER_URL" '{
    SOL: .So11111111111111111111111111111111111111112.usdPrice,
    BTC: .cbbtcf3aa214zXHbiAZQwf4122FBYbraNdFqgw4iMij.usdPrice,
    ETH: .["7vfCXTUXx5WJV5JADk17DUJ4ksgau7utNKj4b963voxs"].usdPrice}' &
  collect_prices binance "$BINANCE_URL" 'map({(.symbol | rtrimstr("USDT")): .price}) | add' &
  collect_prices coingecko "$COINGECKO_URL" '{SOL: .solana.usd, BTC: .bitcoin.usd, ETH: .ethereum.usd}' &
  collect_prices kraken "$KRAKEN_URL" '.result
    | {SOL: .SOLUSD.c[0], BTC: .XXBTZUSD.c[0], ETH: .XETHZUSD.c[0]}' &

  if wait "$ecb_pid" && fiat=$(parse_ecb "$workdir/ecb.xml"); then
    info "  ✓ ecb"
    if saved=$(newer_saved_fiat "$fiat"); then
      warn "ecb: returned older rates than the saved ones, keeping the saved ones"
      fiat="$saved"
    fi
  elif fiat=$(saved_fiat); then
    warn "ecb: no usable rates, keeping the saved ones"
  else
    wait
    die "no usable fiat rates from ECB or $OUTPUT"
  fi
  wait

  other=$(merge_other_fiat)
  jq -r '.warnings[] | "WARN: \(.)"' <<<"$other" >&2
  build_output "$fiat" "$other" "$(load_symbols)" "$workdir"/*.prices >"$workdir/output.json" ||
    die "could not build rates, $OUTPUT is unchanged"
  mv -- "$workdir/output.json" "$OUTPUT"
  info "✓ Updated $OUTPUT with $(jq '.rates | length' "$OUTPUT") rates"
}

main "$@"
