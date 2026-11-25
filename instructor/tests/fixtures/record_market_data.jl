# Record the market-data fixtures of the paper tests. Instructor only; the tests never run this file.
#
# Run from the practicum folder while the market is open:
#
#   ALPACA_CREDENTIALS=<path to the Alpaca credentials file> julia --project=. --startup-file=no instructor/tests/fixtures/record_market_data.jl
#
# The script calls market-data endpoints only (latest trades and quotes, daily bars, option contracts, and option
# snapshots). It places no order and reads no account, order, or position. Each response body is saved as Alpaca
# sent it, through Alpaca.jl's api with a handler that writes the body, so that the tests can rebuild the exact
# DataFrame with Alpaca.jl's own handler. The script then replaces every identifier in the saved bodies (contract
# and asset identifiers, trade identifiers) with zeros. The account, position, and order fixtures are hand-written.
using Alpaca, Dates;

# The fixtures folder, and the credentials path (never inside the practicum folder) -
const FIXTURES = @__DIR__;
const ROOT = normpath(joinpath(@__DIR__, "..", "..", ".."));
credentials_path = get(ENV, "ALPACA_CREDENTIALS", joinpath(homedir(), ".alpaca", "apidata.toml"));
if startswith(normpath(abspath(credentials_path)), ROOT)
    error("The credentials file is inside the practicum folder. Move it out of the folder.");
end
client = load_client(credentials_path);

# The handler writes the body of each page to the file named in RECORD_FILE, and refuses a second page -
const RECORD_FILE = Ref("");
const PAGES = Ref(0);
function record_handler(model::Type, body::String)
    PAGES[] = PAGES[] + 1;
    if PAGES[] > 1
        error("The response of $(RECORD_FILE[]) has more than one page. Narrow the request.");
    end
    write(joinpath(FIXTURES, RECORD_FILE[]), body);
    return Alpaca._default_handler(model, body);
end

# Record one model into one file, and report the number of rows -
function record(name::String, model)
    RECORD_FILE[] = name;
    PAGES[] = 0;
    table = api(client, model; handler = record_handler);
    println(name, ": ", size(table, 1), " rows");
    return table;
end

# Replace the identifiers in a saved body with zeros: UUIDs, and the trade identifier "i" -
function scrub(name::String)
    path = joinpath(FIXTURES, name);
    text = read(path, String);
    text = replace(text, r"[0-9a-fA-F]{8}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{12}" => "00000000-0000-0000-0000-000000000000");
    text = replace(text, r"\"i\":\s*\d+" => "\"i\":0");
    write(path, text);
end

symbols = ["SPY", "AAPL", "TLT", "SGOV"];
record("latest_trades.json", MyStockLatestTradesEndpointModel(symbols = symbols, feed = "iex"));
record("latest_quotes.json", MyStockLatestQuotesEndpointModel(symbols = symbols, feed = "iex"));
record("bars.json", MyStockBarsEndpointModel(symbols = symbols, timeframe = "1Day", start = Date(2026, 9, 1),
    finish = Date(2026, 11, 24), adjustment = "all", feed = "sip", limit = 10000));

# SPY calls near the money over a year of expirations, for the list of expirations of the view -
record("spy_contracts.json", MyOptionContractsEndpointModel(underlying_symbols = "SPY", type = "call",
    expiration_date_gte = Date(2026, 11, 25), expiration_date_lte = Date(2027, 11, 25), strike_price_gte = 715,
    strike_price_lte = 725, limit = 10000));

# AAPL calls and puts from mid December to early January, around Christmas (Friday, December 25, 2026, is a holiday) -
record("aapl_contracts.json", MyOptionContractsEndpointModel(underlying_symbols = "AAPL",
    expiration_date_gte = Date(2026, 12, 14), expiration_date_lte = Date(2027, 1, 8), strike_price_gte = 345,
    strike_price_lte = 365, limit = 10000));

# Snapshots of a far out-of-the-money SPY put and two AAPL calls of December 18, 2026 -
record("option_snapshots.json", MyOptionSnapshotsEndpointModel(symbols = ["SPY261218P00575000",
    "AAPL261218C00355000", "AAPL261218C00360000"]));

# Replace the identifiers in every saved body -
for name ∈ ["latest_trades.json", "latest_quotes.json", "bars.json", "spy_contracts.json", "aapl_contracts.json",
    "option_snapshots.json"]
    scrub(name);
end
println("Recorded at ", Dates.now(Dates.UTC), " UTC.");
