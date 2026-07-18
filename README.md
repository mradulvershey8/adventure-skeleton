# Resilient EMA EA for MetaTrader 5

`Experts/ResilientEmaEA.mq5` is a production-minded, lightweight MT5 Expert Advisor. It trades an EMA crossover on the chart's symbol and timeframe, with safety controls and an on-chart operational dashboard. **It is an example strategy, not a promise of profitability.** Test it in Strategy Tester and on a demo account before considering live use.

## Folder structure

```text
adventure-skeleton/
├── Experts/
│   └── ResilientEmaEA.mq5
└── README.md
```

Install the source in your MT5 data folder as:

```text
MQL5/
└── Experts/
    └── ResilientEmaEA.mq5
```

## Installation and automatic startup

1. In MT5, select **File → Open Data Folder**, then copy the `Experts` folder (or its `.mq5` file) into `MQL5/Experts`.
2. Open the desired symbol and timeframe. The EA uses that chart's data, so it supports any broker-provided symbol and any MT5 timeframe.
3. Drag **ResilientEmaEA** from Navigator → Expert Advisors onto the chart. In its Common tab, allow algorithmic trading; then configure the inputs.
4. Turn on MT5's **Algo Trading/AutoTrading** button. The dashboard will say `RUNNING` only when terminal and EA permissions permit trading.
5. To resume after a Windows restart, configure MT5 to start with Windows and use an MT5 profile/template that restores this chart with the EA attached. Keep the laptop powered, logged in, connected to the internet, and prevent sleep during the intended trading hours. A VPS is not required; the EA runs in the local MT5 terminal.

The EA does not persist a special state file: on startup, `OnInit` recreates indicators and the dashboard, while the terminal/broker retain open positions. It will not duplicate a direction already open under its magic number and obeys the configured maximum position count.

## Compilation

1. Open the `.mq5` file in **MetaEditor** (right-click it in Navigator and choose **Modify**).
2. Press **F7** or choose **Compile**.
3. Confirm the Toolbox/Errors pane reports `0 error(s)`. Refresh Navigator if the compiled EA is not shown.
4. First use **View → Strategy Tester** with realistic broker spread, commissions, and a range of market conditions.

## Strategy and inputs

The entry module reads the last two **closed** candles. It buys when a fast EMA crosses above the slow EMA, or sells when it crosses below. This deliberately evaluates only once per bar, avoiding duplicate intra-bar orders and minimizing CPU use.

| Input | Meaning |
|---|---|
| `InpLots` | Fixed volume used when `InpRiskPercent` is zero. |
| `InpRiskPercent` | Percent of account balance to risk at the stop loss; takes precedence when nonzero and a stop loss is set. |
| `InpStopLossPoints`, `InpTakeProfitPoints`, `InpTrailingPoints` | Exit distances in broker points; zero disables each feature. |
| `InpMaximumTrades` | Maximum positions belonging to this magic number on the attached symbol. |
| `InpMagicNumber` | Ownership identifier; use a distinct value for each independent EA setup. |
| `InpTradingHours` | Broker server-time window in `HH:MM-HH:MM`; overnight ranges are accepted. |
| `InpMaxSpreadPoints` | Blocks new entries above this spread; zero disables it. |
| `InpDailyLossLimit` | Blocks new entries once today’s realized EA P/L is at or below this account-currency loss; zero disables it. |
| `InpFastEmaPeriod`, `InpSlowEmaPeriod` | Signal EMA periods. Slow must exceed fast. |
| `InpSlippagePoints` | Permitted execution-price deviation. |

## Function guide

| Function | Responsibility |
|---|---|
| `OnInit` | Validates inputs, creates reusable EMA handles, configures `CTrade`, starts the timer, and creates the dashboard. |
| `OnTick` | Performs the low-cost once-per-new-bar entry path. |
| `OnTimer` | Detects lost/restored connections, manages trailing stops, and refreshes the dashboard once per second. |
| `OnDeinit` | Stops the timer, releases indicators, and removes the chart label. |
| `CanTrade` | Central gate for connection, AutoTrading, EA permission, schedule, daily loss, and spread checks. |
| `EvaluateEntry` | Reads closed-bar EMA values and sends a crossover signal only when within the trade cap. |
| `PlaceOrder` | Calculates SL/TP and retries only transient requote, off-price, and price-change failures. |
| `CalculateVolume` | Normalizes fixed or stop-loss-based risk volume to the symbol's volume limits. |
| `ManageTrailingStops` | Advances stops only toward profit for positions owned by this EA. |
| Position helpers | Ensure counts and duplicate checks are restricted to the current symbol and magic number. |
| `IsDailyLossLimitReached` | Aggregates today's realized profit, swap, and commission for the magic number. |
| `IsWithinTradingHours` | Validates the configured server-time trading window. |
| Dashboard functions | Create/update one label showing balance, equity, floating P/L, EA open trades, spread, and status. |

## Reliability and performance notes

* Connection loss pauses new orders safely. When MT5 reconnects, the timer logs recovery and normal processing resumes automatically.
* Trade submission logs every failed attempt and uses bounded retries for transient execution prices. Permanent server errors are logged rather than repeatedly retried.
* The EA checks AutoTrading both at terminal level and at EA permission level before entering a trade.
* Indicator handles are created once and released properly; values are copied only at a new bar. The timer handles non-signal maintenance, and the dashboard uses one chart object. These choices keep CPU/RAM use low.
* For additional optimization, keep one EA instance per needed chart, avoid overly short timeframes on many charts, use a sensible timer interval, and avoid enabling verbose terminal logs long-term. Keep `InpMaximumTrades` conservative.
* The daily loss limit is an entry guard, not a guarantee against losses from already-open positions or gaps. Broker execution, fills, stop levels, trading permissions, and market availability remain outside the EA's control.
