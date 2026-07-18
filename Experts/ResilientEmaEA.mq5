//+------------------------------------------------------------------+
//|                                                   ResilientEmaEA |
//| A lightweight, self-contained EMA-crossover Expert Advisor for  |
//| MetaTrader 5.  Attach it to any chart and enable AutoTrading.    |
//+------------------------------------------------------------------+
#property copyright "OpenAI"
#property version   "1.00"
#property strict

#include <Trade/Trade.mqh>

//--- Position size: if RiskPercent is non-zero it takes precedence over Lots.
input double InpLots             = 0.01;       // Fixed lot size (when risk is zero)
input double InpRiskPercent      = 0.0;        // Risk per trade as % of balance (0 = fixed lots)
input int    InpStopLossPoints   = 300;        // Stop loss in points (0 = no SL)
input int    InpTakeProfitPoints = 600;        // Take profit in points (0 = no TP)
input int    InpTrailingPoints   = 200;        // Trailing stop in points (0 = disabled)
input int    InpMaximumTrades    = 1;          // Maximum EA positions on this symbol
input ulong  InpMagicNumber      = 26071601;   // EA magic number
input string InpTradingHours     = "00:00-23:59"; // Server time, HH:MM-HH:MM
input int    InpMaxSpreadPoints  = 30;         // Maximum spread in points (0 = disabled)
input double InpDailyLossLimit   = 0.0;        // Stop after this realized loss (account currency, 0 = disabled)
input int    InpFastEmaPeriod    = 12;         // Fast EMA period
input int    InpSlowEmaPeriod    = 26;         // Slow EMA period
input int    InpSlippagePoints   = 10;         // Maximum price deviation in points

CTrade   trade;
int      fast_ema_handle = INVALID_HANDLE;
int      slow_ema_handle = INVALID_HANDLE;
datetime last_signal_bar = 0;
bool     was_connected = false;
string   dashboard_name = "ResilientEmaEA_Dashboard";

//+------------------------------------------------------------------+
//| Expert initialization. Handles are created once to save CPU.     |
//+------------------------------------------------------------------+
int OnInit()
{
   if(InpLots <= 0.0 || InpMaximumTrades < 1 || InpFastEmaPeriod < 1 ||
      InpSlowEmaPeriod <= InpFastEmaPeriod)
   {
      Print("Invalid inputs: lots/max trades/EMA periods must be valid.");
      return(INIT_PARAMETERS_INCORRECT);
   }

   fast_ema_handle = iMA(_Symbol, _Period, InpFastEmaPeriod, 0, MODE_EMA, PRICE_CLOSE);
   slow_ema_handle = iMA(_Symbol, _Period, InpSlowEmaPeriod, 0, MODE_EMA, PRICE_CLOSE);
   if(fast_ema_handle == INVALID_HANDLE || slow_ema_handle == INVALID_HANDLE)
   {
      PrintFormat("Could not create EMA handles. Error=%d", GetLastError());
      return(INIT_FAILED);
   }

   trade.SetExpertMagicNumber(InpMagicNumber);
   trade.SetDeviationInPoints(InpSlippagePoints);
   trade.SetTypeFillingBySymbol(_Symbol);
   was_connected = (bool)TerminalInfoInteger(TERMINAL_CONNECTED);
   EventSetTimer(1); // Dashboard/recovery work is timer-driven, not tick-driven.
   CreateDashboard();
   PrintFormat("Initialized on %s %s; connected=%s", _Symbol,
               EnumToString(_Period), was_connected ? "true" : "false");
   return(INIT_SUCCEEDED);
}

//+------------------------------------------------------------------+
//| Main signal path. Runs only once per completed chart bar.        |
//+------------------------------------------------------------------+
void OnTick()
{
   if(!CanTrade())
      return;

   datetime current_bar = iTime(_Symbol, _Period, 0);
   if(current_bar == 0 || current_bar == last_signal_bar)
      return;
   last_signal_bar = current_bar;
   EvaluateEntry();
}

//+------------------------------------------------------------------+
//| Low-cost periodic work: connection state, trailing stop, panel. |
//+------------------------------------------------------------------+
void OnTimer()
{
   bool connected = (bool)TerminalInfoInteger(TERMINAL_CONNECTED);
   if(connected && !was_connected)
      Print("Connection restored. EA is resuming normal operation.");
   else if(!connected && was_connected)
      Print("Connection lost. New orders are paused until it returns.");
   was_connected = connected;

   if(connected)
      ManageTrailingStops();
   UpdateDashboard();
}

//+------------------------------------------------------------------+
//| Expert shutdown: release terminal resources and chart objects.  |
//+------------------------------------------------------------------+
void OnDeinit(const int reason)
{
   EventKillTimer();
   if(fast_ema_handle != INVALID_HANDLE) IndicatorRelease(fast_ema_handle);
   if(slow_ema_handle != INVALID_HANDLE) IndicatorRelease(slow_ema_handle);
   ObjectDelete(0, dashboard_name);
   PrintFormat("Deinitialized. Reason=%d", reason);
}

//+------------------------------------------------------------------+
//| Checks conditions common to every new entry.                    |
//+------------------------------------------------------------------+
bool CanTrade()
{
   if(!TerminalInfoInteger(TERMINAL_CONNECTED)) return(false);
   if(!TerminalInfoInteger(TERMINAL_TRADE_ALLOWED))
   {
      Print("AutoTrading/terminal trading is disabled; waiting.");
      return(false);
   }
   if(!MQLInfoInteger(MQL_TRADE_ALLOWED))
   {
      Print("EA live trading permission is disabled; waiting.");
      return(false);
   }
   if(!IsWithinTradingHours() || IsDailyLossLimitReached()) return(false);
   MqlTick tick;
   if(!SymbolInfoTick(_Symbol, tick)) return(false);
   if(InpMaxSpreadPoints > 0 && (tick.ask - tick.bid) / _Point > InpMaxSpreadPoints)
      return(false);
   return(true);
}

//+------------------------------------------------------------------+
//| Detects a crossover from the two last *closed* candles.         |
//+------------------------------------------------------------------+
void EvaluateEntry()
{
   if(CountOurPositions() >= InpMaximumTrades) return;
   // Read shifts separately so the closed-bar ordering is unambiguous:
   // shift 1 is the most recently closed bar, shift 2 is the one before it.
   double fast_current[1], fast_previous[1], slow_current[1], slow_previous[1];
   if(CopyBuffer(fast_ema_handle, 0, 1, 1, fast_current) != 1 ||
      CopyBuffer(fast_ema_handle, 0, 2, 1, fast_previous) != 1 ||
      CopyBuffer(slow_ema_handle, 0, 1, 1, slow_current) != 1 ||
      CopyBuffer(slow_ema_handle, 0, 2, 1, slow_previous) != 1)
   {
      PrintFormat("EMA data unavailable. Error=%d", GetLastError());
      return;
   }

   bool buy_signal  = (fast_previous[0] <= slow_previous[0] && fast_current[0] > slow_current[0]);
   bool sell_signal = (fast_previous[0] >= slow_previous[0] && fast_current[0] < slow_current[0]);
   if(buy_signal && !HasPositionType(POSITION_TYPE_BUY))  PlaceOrder(ORDER_TYPE_BUY);
   if(sell_signal && !HasPositionType(POSITION_TYPE_SELL)) PlaceOrder(ORDER_TYPE_SELL);
}

//+------------------------------------------------------------------+
//| Submits an order and retries transient requote/price failures.  |
//+------------------------------------------------------------------+
bool PlaceOrder(const ENUM_ORDER_TYPE type)
{
   MqlTick tick;
   if(!SymbolInfoTick(_Symbol, tick)) return(false);
   double volume = CalculateVolume(type == ORDER_TYPE_BUY ? tick.ask : tick.bid);
   if(volume <= 0.0) return(false);
   double sl = 0.0, tp = 0.0;
   double price = (type == ORDER_TYPE_BUY ? tick.ask : tick.bid);
   if(InpStopLossPoints > 0)
      sl = NormalizeDouble(price + (type == ORDER_TYPE_BUY ? -1 : 1) * InpStopLossPoints * _Point, _Digits);
   if(InpTakeProfitPoints > 0)
      tp = NormalizeDouble(price + (type == ORDER_TYPE_BUY ? 1 : -1) * InpTakeProfitPoints * _Point, _Digits);

   for(int attempt = 1; attempt <= 3; ++attempt)
   {
      ResetLastError();
      bool submitted = (type == ORDER_TYPE_BUY) ? trade.Buy(volume, _Symbol, 0.0, sl, tp, "EMA cross")
                                                 : trade.Sell(volume, _Symbol, 0.0, sl, tp, "EMA cross");
      uint code = trade.ResultRetcode();
      if(submitted && (code == TRADE_RETCODE_DONE || code == TRADE_RETCODE_PLACED || code == TRADE_RETCODE_DONE_PARTIAL))
      {
         PrintFormat("%s opened: %.2f lots, ticket=%I64u", type == ORDER_TYPE_BUY ? "Buy" : "Sell", volume, trade.ResultOrder());
         return(true);
      }
      PrintFormat("Order attempt %d failed. retcode=%u (%s), error=%d", attempt, code, trade.ResultRetcodeDescription(), GetLastError());
      if(code != TRADE_RETCODE_REQUOTE && code != TRADE_RETCODE_PRICE_CHANGED && code != TRADE_RETCODE_PRICE_OFF)
         break;
      Sleep(250); // bounded retry only for transient pricing errors
   }
   return(false);
}

//+------------------------------------------------------------------+
//| Returns normalized fixed or risk-based position volume.         |
//+------------------------------------------------------------------+
double CalculateVolume(const double price)
{
   double volume = InpLots;
   if(InpRiskPercent > 0.0 && InpStopLossPoints > 0)
   {
      double tick_size = SymbolInfoDouble(_Symbol, SYMBOL_TRADE_TICK_SIZE);
      double tick_value = SymbolInfoDouble(_Symbol, SYMBOL_TRADE_TICK_VALUE_LOSS);
      if(tick_size > 0.0 && tick_value > 0.0)
      {
         double risk_money = AccountInfoDouble(ACCOUNT_BALANCE) * InpRiskPercent / 100.0;
         double loss_per_lot = InpStopLossPoints * _Point / tick_size * tick_value;
         if(loss_per_lot > 0.0) volume = risk_money / loss_per_lot;
      }
   }
   double min_vol = SymbolInfoDouble(_Symbol, SYMBOL_VOLUME_MIN);
   double max_vol = SymbolInfoDouble(_Symbol, SYMBOL_VOLUME_MAX);
   double step = SymbolInfoDouble(_Symbol, SYMBOL_VOLUME_STEP);
   if(step <= 0.0) return(0.0);
   volume = MathFloor(volume / step) * step;
   return(NormalizeDouble(MathMax(min_vol, MathMin(max_vol, volume)), 2));
}

//+------------------------------------------------------------------+
//| Moves stops in a favorable direction; never loosens protection. |
//+------------------------------------------------------------------+
void ManageTrailingStops()
{
   if(InpTrailingPoints <= 0) return;
   MqlTick tick;
   if(!SymbolInfoTick(_Symbol, tick)) return;
   for(int i = PositionsTotal() - 1; i >= 0; --i)
   {
      ulong ticket = PositionGetTicket(i);
      if(ticket == 0 || !IsOurSelectedPosition()) continue;
      ENUM_POSITION_TYPE type = (ENUM_POSITION_TYPE)PositionGetInteger(POSITION_TYPE);
      double old_sl = PositionGetDouble(POSITION_SL), tp = PositionGetDouble(POSITION_TP);
      double new_sl = NormalizeDouble(type == POSITION_TYPE_BUY ? tick.bid - InpTrailingPoints * _Point : tick.ask + InpTrailingPoints * _Point, _Digits);
      bool improve = (type == POSITION_TYPE_BUY && (old_sl == 0.0 || new_sl > old_sl) && new_sl < tick.bid) ||
                     (type == POSITION_TYPE_SELL && (old_sl == 0.0 || new_sl < old_sl) && new_sl > tick.ask);
      if(improve && !trade.PositionModify(ticket, new_sl, tp))
         PrintFormat("Trailing stop update failed for %I64u: %s", ticket, trade.ResultRetcodeDescription());
   }
}

//+------------------------------------------------------------------+
//| Position helpers isolate magic/symbol ownership checks.         |
//+------------------------------------------------------------------+
bool IsOurSelectedPosition()
{
   return(PositionGetString(POSITION_SYMBOL) == _Symbol && (ulong)PositionGetInteger(POSITION_MAGIC) == InpMagicNumber);
}
int CountOurPositions()
{
   int count = 0;
   for(int i = PositionsTotal() - 1; i >= 0; --i)
      if(PositionGetTicket(i) != 0 && IsOurSelectedPosition()) ++count;
   return(count);
}
bool HasPositionType(const ENUM_POSITION_TYPE wanted_type)
{
   for(int i = PositionsTotal() - 1; i >= 0; --i)
      if(PositionGetTicket(i) != 0 && IsOurSelectedPosition() && (ENUM_POSITION_TYPE)PositionGetInteger(POSITION_TYPE) == wanted_type) return(true);
   return(false);
}

//+------------------------------------------------------------------+
//| Sums today's closed deal P/L (profit, swap and commission).     |
//+------------------------------------------------------------------+
bool IsDailyLossLimitReached()
{
   if(InpDailyLossLimit <= 0.0) return(false);
   datetime start = StringToTime(TimeToString(TimeCurrent(), TIME_DATE));
   if(!HistorySelect(start, TimeCurrent())) return(false);
   double pnl = 0.0;
   for(int i = HistoryDealsTotal() - 1; i >= 0; --i)
   {
      ulong deal = HistoryDealGetTicket(i);
      if((ulong)HistoryDealGetInteger(deal, DEAL_MAGIC) != InpMagicNumber) continue;
      ENUM_DEAL_ENTRY entry = (ENUM_DEAL_ENTRY)HistoryDealGetInteger(deal, DEAL_ENTRY);
      if(entry != DEAL_ENTRY_OUT && entry != DEAL_ENTRY_INOUT) continue; // realized exits only
      pnl += HistoryDealGetDouble(deal, DEAL_PROFIT) + HistoryDealGetDouble(deal, DEAL_SWAP) + HistoryDealGetDouble(deal, DEAL_COMMISSION);
   }
   return(pnl <= -InpDailyLossLimit);
}

//+------------------------------------------------------------------+
//| Parses a same-day or overnight HH:MM-HH:MM server-time window.  |
//+------------------------------------------------------------------+
bool IsWithinTradingHours()
{
   string parts[];
   if(StringSplit(InpTradingHours, '-', parts) != 2) return(false);
   datetime now = TimeCurrent();
   datetime start = StringToTime(TimeToString(now, TIME_DATE) + " " + parts[0]);
   datetime end = StringToTime(TimeToString(now, TIME_DATE) + " " + parts[1]);
   if(start == 0 || end == 0) return(false);
   if(end >= start) return(now >= start && now <= end);
   return(now >= start || now <= end); // overnight window, e.g. 22:00-06:00
}

//+------------------------------------------------------------------+
//| Chart dashboard: one label is cheaper than multiple objects.    |
//+------------------------------------------------------------------+
void CreateDashboard()
{
   ObjectCreate(0, dashboard_name, OBJ_LABEL, 0, 0, 0);
   ObjectSetInteger(0, dashboard_name, OBJPROP_CORNER, CORNER_LEFT_UPPER);
   ObjectSetInteger(0, dashboard_name, OBJPROP_XDISTANCE, 10);
   ObjectSetInteger(0, dashboard_name, OBJPROP_YDISTANCE, 20);
   ObjectSetInteger(0, dashboard_name, OBJPROP_FONTSIZE, 10);
   ObjectSetString(0, dashboard_name, OBJPROP_FONT, "Consolas");
   ObjectSetInteger(0, dashboard_name, OBJPROP_COLOR, clrWhite);
   UpdateDashboard();
}
void UpdateDashboard()
{
   MqlTick tick; SymbolInfoTick(_Symbol, tick);
   double spread = (tick.ask - tick.bid) / _Point;
   string status = !TerminalInfoInteger(TERMINAL_CONNECTED) ? "OFFLINE - waiting" :
                   !TerminalInfoInteger(TERMINAL_TRADE_ALLOWED) ? "AutoTrading OFF" :
                   !MQLInfoInteger(MQL_TRADE_ALLOWED) ? "EA trading OFF" : "RUNNING";
   string text = StringFormat("Resilient EMA EA\nBalance: %.2f\nEquity: %.2f\nFloating P/L: %.2f\nOpen Trades: %d\nSpread: %.1f pts\nStatus: %s",
                              AccountInfoDouble(ACCOUNT_BALANCE), AccountInfoDouble(ACCOUNT_EQUITY),
                              AccountInfoDouble(ACCOUNT_PROFIT), CountOurPositions(), spread, status);
   ObjectSetString(0, dashboard_name, OBJPROP_TEXT, text);
}
