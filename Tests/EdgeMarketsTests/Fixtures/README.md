Real responses saved from Yahoo Finance (ADR 0004). `QuoteProviderTests` parses them, so a change
in Yahoo's format fails a test instead of showing wrong prices.

To refresh after Yahoo changes (public market data only, nothing personal):

    B=https://query1.finance.yahoo.com
    curl -sA "Mozilla/5.0 (Macintosh) EdgeDeck" "$B/v8/finance/chart/AAPL?interval=1d&range=1d" -o chart-equity.json
    curl -sA "Mozilla/5.0 (Macintosh) EdgeDeck" "$B/v8/finance/chart/BRLEUR=X?interval=1d&range=1d" -o chart-currency.json
    curl -sA "Mozilla/5.0 (Macintosh) EdgeDeck" "$B/v8/finance/chart/NOSUCHTICKERXYZ?interval=1d&range=1d" -o chart-unknown.json
    curl -sA "Mozilla/5.0 (Macintosh) EdgeDeck" "$B/v1/finance/search?q=petrobras&quotesCount=8&newsCount=0" -o search.json
