# The Alpaca paper test

You will run one of your two funds in your own Alpaca paper account. `run.jl paper` writes a **ticket**, the day's orders and their limit prices. Each ticket order has a tag so that the next run can match the fill to the order.

## Set up your paper account

1. Start with a fresh Alpaca paper account: no positions, no open orders, and equity (the account's total value) of at least USD 99,000. Reset an account that is not fresh to USD 100,000 in the paper dashboard. Use the API key and secret for the paper account you will trade.
2. Copy the credentials template to `~/.alpaca/apidata.toml`. Keep the paper endpoint as given and replace the key and secret placeholders in your copy. If you use a different file, set `ALPACA_CREDENTIALS` to its absolute path in the terminal where you run Julia and start your AI assistant. Keep the credentials file outside the practicum folder and treat the key and secret like passwords. [Credentials template](alpaca-mcp/conf/apidata-template.toml)
3. Set `deploy` to the name of the fund you chose after comparing the backtest and stress test. Use the same fund settings throughout the paper test so the report describes one fund. [Fund settings](config/funds.toml)

## Run and place a ticket

Run `run.jl paper` from the practicum folder during market hours each trading day. The first run checks for a fresh account. Each later run asks Alpaca to cancel open practicum orders, reads confirmed fills and positions, updates the fund's books, and writes a new ticket using the latest prices and quotes. Alpaca accepts the sale of a covered call only when the account already holds the shares, so a ticket that buys the shares of a covered call leaves out the call. Run `run.jl paper` again once those shares fill, and that run sells the call.

### Place the ticket with an AI assistant

1. Write the ticket.

   ```text
   julia --project=. --startup-file=no run.jl paper
   ```

2. Open the Markdown ticket at the printed path. Review its orders, quantities, limit prices, and notes. When the fund's strike or expiration is not listed, the ticket records the change or explains why the order was dropped.
3. Start Claude Code or Codex in the practicum folder and enable the bundled `alpaca` server when prompted. Ask the assistant to **place the orders in the ticket path printed by the command**. Confirm the tool calls for that ticket. [Alpaca server](alpaca-mcp/)

### Place the ticket from the terminal

Run this command in place of `run.jl paper`. Open the Markdown ticket at the path printed in the terminal. Review each order and answer `y` to send the order or `n` to skip it.

```text
julia --project=. --startup-file=no run.jl paper --send
```

Use one way to place a ticket. A second run on the same day asks Alpaca to cancel earlier open practicum orders and writes a new ticket with new tags. A pending cancellation is recorded after Alpaca reports the final status and quantity filled.

## Read the paper results

Run on at least five distinct trading days. Look for a matched fill with a positive quantity in each of the equity, fixed income, and options sleeves. A partial fill counts once Alpaca confirms the quantity. A fill whose tag, symbol, side, or ordered quantity differs from the ticket appears as unmatched. If you need to record the last ticket's fills before the deadline, wait for the fills, run `run.jl paper` again, and leave the new ticket unsent.

```text
julia --project=. --startup-file=no run.jl report
```

Open `results/FundReport.html` and compare the paper fills and fund value with the model results. The paper section reads `logs/paper/fills.csv` and `logs/paper/books.csv`. The ledger credits distributions and USDG rewards. It charges dividends owed on shorts and interest on margin loans. The ledger checks the broker's activities so that distributions and interest enter the books once. The report uses the fund value after the ledger adjustments. Leave the paper logs as the paper test wrote them.

## Margin and fixed income

The books add 30% of long stock value and 30% of the absolute value of short stock positions to set the stock maintenance requirement. The books charge 6.50% per year on the overnight loan, with a daily charge for each calendar day. The paper ticket puts margin-call orders before the fund's own orders. SGOV and TLT shares can secure short options. The maintenance requirement includes the full value of any USDG holding and the books credit a 7% annual reward to the fund's books. In the stress test, USDG can lose its USD 1.00 peg for part of a path.

**A margin call after a 35% price fall.** A fund starts with USD 200,000 in stock and a USD 100,000 loan. The fund reaches the 30% maintenance line after the stock falls 28.6%. At a 35% fall, the stock is worth USD 130,000 and the fund's equity is USD 30,000. The fund must sell USD 30,000 in stock and use the proceeds to repay part of the loan. If the price then recovers fully, the fund ends near USD 84,000 before trading costs and interest. A fund that put USD 100,000 into the same stock with no loan ends at USD 100,000.
