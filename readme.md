# Currency Exchange Rates API

Automated exchange rate aggregator providing USD-based rates for fiat currencies and major cryptocurrencies (Bitcoin, Solana & Ethereum). Updates several times a day via GitHub Actions.

## 🔡 API Endpoint

```
https://cdn.jsdelivr.net/gh/anvme/currency@main/latest.json
```

### Why Use jsDelivr CDN?

**jsDelivr CDN is recommended over raw GitHub links** for production use because it provides:
- **Global edge caching** - 99.9% uptime with servers worldwide for faster response times
- **Production-grade reliability** - Enterprise CDN infrastructure vs GitHub's rate-limited raw content
- **Bandwidth optimization** - Reduced load on GitHub's servers and better performance for your users


## 📦 Response Format example

```json
{
  "updated": "2025-10-28T20:10:29.665Z",
  "base": "USD",
  "fiatDate": "2025-10-28",
  "otherFiatDate": "2025-10-28",
  "rates": {
    "USD": 1,
    "EUR": 0.927,
    "GBP": 0.753,
    "JPY": 152.29,
    ...
    "SOL": 194.25,
    "BTC": 113154.6,
    "ETH": 4025.1
  },
  "symbols": {
    "USD": "$",
    "EUR": "€",
    "GBP": "£",
    ...
  }
}
```

### Response Fields Explained

- **`updated`**: ISO 8601 timestamp of when the data was last refreshed
- **`base`**: Base currency for all rates is USD
- **`fiatDate`**: Date of fiat currency rates from European Central Bank
- **`otherFiatDate`**: Date of the fiat rates that ECB does not publish (the oldest one, if they differ). They come from the central banks of Ukraine and Russia, and are checked against US Treasury data. A currency is left out if it has no recent rate, and this field is missing if none of them has
- **`rates`**: Object containing all exchange rates where `1 USD = X units` of target currency
- **`symbols`**: The usual short symbol of each currency in `rates`

### Currency Codes Explained

**Fiat Currencies (Traditional Money):**
- **USD** - United States Dollar
- **EUR** - Euro
- **JPY** - Japanese Yen
- **GBP** - British Pound Sterling
- **CNY** - Chinese Yuan
- **AUD** - Australian Dollar
- **CAD** - Canadian Dollar
- **CHF** - Swiss Franc
- **HKD** - Hong Kong Dollar
- **SGD** - Singapore Dollar
- **NZD** - New Zealand Dollar
- **SEK** - Swedish Krona
- **KRW** - South Korean Won
- **NOK** - Norwegian Krone
- **INR** - Indian Rupee
- **MXN** - Mexican Peso
- **BRL** - Brazilian Real
- **ZAR** - South African Rand
- **TRY** - Turkish Lira
- **DKK** - Danish Krone
- **PLN** - Polish Zloty
- **CZK** - Czech Koruna
- **ILS** - Israeli New Shekel
- **THB** - Thai Baht
- **MYR** - Malaysian Ringgit
- **PHP** - Philippine Peso
- **IDR** - Indonesian Rupiah
- **HUF** - Hungarian Forint
- **RON** - Romanian Leu
- **ISK** - Icelandic Króna

**Fiat Currencies from the Central Banks of Ukraine and Russia:**
- **RUB** - Russian Ruble
- **UAH** - Ukrainian Hryvnia
- **AED** - United Arab Emirates Dirham
- **AMD** - Armenian Dram
- **AZN** - Azerbaijani Manat
- **BDT** - Bangladeshi Taka
- **BHD** - Bahraini Dinar
- **BOB** - Bolivian Boliviano
- **BYN** - Belarusian Ruble
- **DZD** - Algerian Dinar
- **EGP** - Egyptian Pound
- **ETB** - Ethiopian Birr
- **GEL** - Georgian Lari
- **KGS** - Kyrgyzstani Som
- **KZT** - Kazakhstani Tenge
- **LBP** - Lebanese Pound
- **MDL** - Moldovan Leu
- **MNT** - Mongolian Tugrik
- **NGN** - Nigerian Naira
- **OMR** - Omani Rial
- **QAR** - Qatari Riyal
- **RSD** - Serbian Dinar
- **SAR** - Saudi Riyal
- **TJS** - Tajikistani Somoni
- **TMT** - Turkmenistani Manat
- **TND** - Tunisian Dinar
- **UZS** - Uzbekistani Som
- **VND** - Vietnamese Dong

**Cryptocurrencies:**
- **BTC** - Bitcoin
- **SOL** - Solana
- **ETH** - Ethereum

### Currency Symbols

`latest.json` already includes the usual symbols. Several currencies share one, such as `$`, so a separate file also has a unique version of each:

```
https://cdn.jsdelivr.net/gh/anvme/currency@main/symbols.json
```

```json
"USD": {"symbol": "$", "unique": "$"},
"CAD": {"symbol": "$", "unique": "CA$"},
"SEK": {"symbol": "kr", "unique": "SEK"}
```

- **`symbol`**: The usual short symbol. Several currencies can share one, such as `$`, `¥` or `kr`
- **`unique`**: Different for every currency, so use it when showing several together. It is the currency code when no distinct symbol exists

`Ξ` (ETH) and `◎` (SOL) are community conventions, not official currency signs. Arabic symbols such as `د.إ` are written right to left.

## 💻 Usage Examples
📚 [Usage Examples](usage-example.md) - JavaScript, Python, Go, Rust, and more!

## 📊 Update Frequency

- **Fiat currencies:** Daily (weekdays ~4pm) from European Central Bank
- **Other fiat currencies:** Official daily rates from the National Bank of Ukraine and the Bank of Russia
- **Cryptocurrencies:** On every workflow run
- **Workflow runs:** Scheduled every 30 minutes, but GitHub often delays or skips runs, so expect several updates a day. Check `updated` for the exact time

## 💡 Pro Tips

- **In browsers, use `fetch(url, { cache: 'no-cache' })`**. jsDelivr tells browsers to keep the file for 7 days, so without it your users may see old rates. The browser then checks for a new version each time, and only downloads the file again if it changed
- **Cache responses** locally to reduce API calls
- **Implement retry logic** for production applications
- **Monitor the `updated` field** to ensure data freshness
- **Ignore unknown fields** when parsing, because new ones may be added
- **Store rates locally** and refresh only when needed

## 🔒 Rate Limits

- **No rate limits** on jsDelivr CDN!
- **Best practice:** Cache responses for at least 20 minutes to reduce unnecessary requests

## 📄 License

Free to use

## 🤝 Contributing

This API is maintained automatically via GitHub Actions. For issues or feature requests, please visit the GitHub repository.

---

**Need help?** Open an issue on GitHub or check the documentation for your specific programming language above.
