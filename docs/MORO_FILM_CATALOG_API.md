# MORO film catalog

## App-facing API
- `GET /v1/stocks.json`: localized stock list, personality, palette and ordering.
- `GET /v1/stocks/{stockId}.json`: detail response projected by stock ID from `stock-details.json`.

Both API responses use locale-keyed values `{ "en": "...", "vi": "..." }`; the app selects locale and falls back to `en`. App API data excludes RSP look IDs, LookArguments, LUT parameters and render tuning.

## RSP-local catalog
`Sources/RawCore/Resources/FilmCatalog/looks.json` contains all 18 LookSpec/FilmFinish definitions, plus stock-specific LookArguments and render arguments. Six mappings are active; seven legacy mappings remain pending and fail explicitly when resolved.

MORO API owns presentation/localization. RSP owns image-processing parameters.
