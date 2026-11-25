# The Alpaca Server
This folder holds a [Model Context Protocol (MCP)](https://modelcontextprotocol.io) server that connects an AI assistant, either the [Claude Code command-line tool](https://code.claude.com/docs/en/overview) or the [Codex command-line tool](https://developers.openai.com/codex/cli), to your [Alpaca paper trading account](https://docs.alpaca.markets/docs/paper-trading). In the paper test, the assistant uses this server to place the orders of the day's ticket. The server runs with the practicum's Julia environment, the folder above this one, so it uses the same Alpaca package as `julia run.jl paper`.

`PAPER-TRADING.md`, in the practicum folder, walks through the whole paper test. This file covers the server.

___

## Setup
1. __Add your credentials.__ Copy `conf/apidata-template.toml` to `~/.alpaca/apidata.toml`, and paste the key and secret from your [Alpaca paper dashboard](https://app.alpaca.markets/paper/dashboard/overview) between the quotes. `julia run.jl paper` reads the same file. To keep the file somewhere else, set `ALPACA_CREDENTIALS` to its path.
2. __Install an assistant.__ Install the Claude Code or the Codex command-line tool. Claude Code needs a Claude plan or a Claude Console account. Codex needs a ChatGPT plan or an OpenAI API key.

The server works only with paper accounts: it refuses a credentials file whose endpoint is not `https://paper-api.alpaca.markets/v2`. It also refuses a credentials file inside the practicum folder, so that a commit or a submission never carries your keys. Your key and secret stay in the server, and the assistant never sees them.

Open a terminal in the practicum folder, the folder above this one, and start your assistant:

* __Claude Code:__ Run `claude`. Claude Code finds the `alpaca` server in the practicum folder's `.mcp.json` and asks whether to use it. Choose __Use this MCP server__, and type `/mcp` to check that the server is connected.
* __Codex:__ Run `codex`. If Codex asks whether to trust the practicum folder, answer yes, so that Codex reads the practicum folder's `.codex/config.toml`. Type `/mcp` to check that the server is connected.

This folder has the same two files, [.mcp.json](.mcp.json) and [.codex/config.toml](.codex/config.toml), so the server also starts when you open the assistant here.

___

## Placing a Ticket
`julia run.jl paper` writes the day's ticket to `logs/paper/` in the practicum folder, and prints the line to type into the assistant:

```text
Place the orders in logs/paper/ticket-2026-11-30.md.
```

The assistant shows each order before it is sent and asks for your approval. Each order of the ticket names its MCP tool and its arguments. The `client_order_id` of each order is its tag, and the next `julia run.jl paper` matches each fill to the ticket by that tag. An order whose symbol, side, or quantity differs from the ticket shows as unmatched in the fills log.

___

## The Tools
The server has 74 tools in seven groups: the account, orders and positions, watchlists, stocks, options, crypto, and news and other market data. The tools for stocks outside the US, company logos, and bond prices need a paid market-data plan, and they return an error on a free paper account.

The `submit_order`, `submit_option_order`, and `submit_crypto_order` tools place orders for stocks and ETFs, option contracts, and USDG. Each leg of an option order names its `position_intent`: `buy_to_open` or `sell_to_open` opens a position, and `buy_to_close` or `sell_to_close` closes one. The other tools read the account, the positions, the orders, and the market data, so you can also ask the assistant about your account in plain English.

___

## The Server Code
* The [server.jl](server.jl) file loads the code, reads the credentials file, builds the server, and answers the messages from the assistant.
* The [src/Catalog.jl](src/Catalog.jl) file holds the instructions that the server sends to the assistant, and builds the server from the tools of each group.
* Each file in [src/catalog](src/catalog) holds the tools of one group: the name, description, and inputs of each tool, and the code that runs it.
* The [src/Tools.jl](src/Tools.jl) file checks the inputs of each tool call and turns each result into table rows for the assistant.
* The [src/Utility.jl](src/Utility.jl) file reads the credentials file and checks that it uses the paper endpoint.
* The [src/Server.jl](src/Server.jl), [src/Types.jl](src/Types.jl), and [src/Factory.jl](src/Factory.jl) files hold the code that answers each message and the types that describe a tool and a server.

___

## Disclaimer and Risks
__This content is offered solely for training and informational purposes__. No offer or solicitation to buy or sell securities or derivative products or any investment or trading advice or strategy is made, given, or endorsed by the teaching team.

__Trading involves risk__. Carefully review your financial situation before investing in securities, futures contracts, options, or commodity interests. Past performance, whether actual or indicated by historical tests of strategies, is no guarantee of future performance or success.

__You are fully responsible for any investment or trading decisions you make__. Such decisions should be based solely on evaluating your financial circumstances, investment or trading objectives, risk tolerance, and liquidity needs.
