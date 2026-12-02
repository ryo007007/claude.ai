//+------------------------------------------------------------------+
//| EMAAlignmentEngine.mqh                                           |
//| H4/H1/M15 200EMA + 圧縮の押し目 / 戻り判定 (緩和版)               |
//|                                                                    |
//|  v2.1 変更点 (v2.0→v2.1):                                         |
//|  ・トレンド条件緩和: 3期間中2つ以上が同方向でOK                     |
//|  ・距離条件緩和: 固定2.0倍に変更 (v1.53の1.0→2.0)                  |
//|  ・アライメント条件緩和: EMA差がATR×1.5以内ならOK                  |
//|  ・ゾーン条件緩和: 深さスコア20以上で許容                          |
//|  ・v1.53互換モード: InpEMAAlignStrict=falseでv1.53同等の検知率      |
//+------------------------------------------------------------------+
#property copyright "EMA Alignment Engine v2.1"
#property version   "2.10"

struct EMA_ALIGN_Result
  {
   bool   ready;
   int    dir;           // 1=買い, -1=売り, 0=なし
   double emaH4;
   double emaH1;
   double emaM15;
   double emaD1;
   double price;
   int    slopeH4;
   double slopeH4Val; // A-3：H4 200EMAの、傾きの、大きさ（価格の差）。向きだけの slopeH4 とは、別
   int    slopeH4Med;
   int    slopeH4Long;
   int    slopeH1;
   int    slopeM15;
   int    slopeD1;
   int    pricePos;
   int    pricePosH4;
   int    pricePosM15;
   double atrH4;
   double distH4;
   double distH1;
   int    depthScore;
   int    trendStrength;
   int    alignmentScore;
   int    divergence;
   int    eqs;
   double dynamicATRMult;
   string zoneLabel;
  };

struct EMA_AlignHandle
  {
   string symbol;
   int    hH4;
   int    hH1;
   int    hM15;
   int    hD1;
   int    hATRH4;
  };

EMA_AlignHandle g_emaHandles[];
int             g_emaHandlePeriod = 200;

//+------------------------------------------------------------------+
void EMA_AlignRelease()
  {
   for(int i = 0; i < ArraySize(g_emaHandles); i++)
     {
      if(g_emaHandles[i].hH4 > 0)   IndicatorRelease(g_emaHandles[i].hH4);
      if(g_emaHandles[i].hH1 > 0)   IndicatorRelease(g_emaHandles[i].hH1);
      if(g_emaHandles[i].hM15 > 0)  IndicatorRelease(g_emaHandles[i].hM15);
      if(g_emaHandles[i].hD1 > 0)   IndicatorRelease(g_emaHandles[i].hD1);
      if(g_emaHandles[i].hATRH4 > 0) IndicatorRelease(g_emaHandles[i].hATRH4);
     }
   ArrayResize(g_emaHandles, 0);
  }


//+------------------------------------------------------------------+
//| 3. 前の数字を、GlobalVariable に、保存する / 読み込む              |
//| 切り替えても、前の数字を、すぐ出すため                             |
//+------------------------------------------------------------------+
string EMA_AlignGVKey(const string symbol, const string field)
  {
   return "CCOMP_EMA_" + symbol + "_" + field;
  }

void EMA_AlignSaveGV(const string symbol, const EMA_ALIGN_Result &r)
  {
   if(!r.ready) return;
   GlobalVariableSet(EMA_AlignGVKey(symbol, "READY"), 1.0);
   GlobalVariableSet(EMA_AlignGVKey(symbol, "SLOPEH4"), (double)r.slopeH4);
   GlobalVariableSet(EMA_AlignGVKey(symbol, "POSH4"), (double)r.pricePosH4);
   GlobalVariableSet(EMA_AlignGVKey(symbol, "POS"), (double)r.pricePos);
   GlobalVariableSet(EMA_AlignGVKey(symbol, "DISTH4"), r.distH4);
   GlobalVariableSet(EMA_AlignGVKey(symbol, "ATRH4"), r.atrH4);
   GlobalVariableSet(EMA_AlignGVKey(symbol, "DIR"), (double)r.dir);
   GlobalVariableSet(EMA_AlignGVKey(symbol, "EQS"), (double)r.eqs);
   GlobalVariableSet(EMA_AlignGVKey(symbol, "TIME"), (double)TimeCurrent());
  }

bool EMA_AlignLoadGV(const string symbol, EMA_ALIGN_Result &r)
  {
   string key = EMA_AlignGVKey(symbol, "READY");
   if(!GlobalVariableCheck(key)) return false;
   if(GlobalVariableGet(key) < 0.5) return false;

   ZeroMemory(r);
   r.ready = true;
   r.slopeH4 = (int)GlobalVariableGet(EMA_AlignGVKey(symbol, "SLOPEH4"));
   r.pricePosH4 = (int)GlobalVariableGet(EMA_AlignGVKey(symbol, "POSH4"));
   r.pricePos = (int)GlobalVariableGet(EMA_AlignGVKey(symbol, "POS"));
   r.distH4 = GlobalVariableGet(EMA_AlignGVKey(symbol, "DISTH4"));
   r.atrH4 = GlobalVariableGet(EMA_AlignGVKey(symbol, "ATRH4"));
   r.dir = (int)GlobalVariableGet(EMA_AlignGVKey(symbol, "DIR"));
   r.eqs = (int)GlobalVariableGet(EMA_AlignGVKey(symbol, "EQS"));
   return true;
  }

//+------------------------------------------------------------------+
bool EMA_GetValue(const int handle, const int shift, double &out)
  {
   if(handle <= 0) return false;
   double buf[1];
   if(CopyBuffer(handle, 0, shift, 1, buf) != 1) return false;
   out = buf[0];
   return true;
  }

//+------------------------------------------------------------------+
int EMA_AlignHandleIndex(const string symbol, const int emaPeriod,
                         const bool useD1, const bool useH4, const bool useM15)
  {
   for(int i = 0; i < ArraySize(g_emaHandles); i++)
      if(g_emaHandles[i].symbol == symbol)
        {
         SymbolSelect(symbol, true); // 気配値に出す（2回目以降も呼んでOK）
         if(g_emaHandles[i].hH1 <= 0) // ← これを足す
            g_emaHandles[i].hH1 = iMA(symbol, PERIOD_H1, emaPeriod, 0, MODE_EMA, PRICE_CLOSE);
         if(useH4 && g_emaHandles[i].hH4 <= 0)
            g_emaHandles[i].hH4 = iMA(symbol, PERIOD_H4, emaPeriod, 0, MODE_EMA, PRICE_CLOSE);
         if(useH4 && g_emaHandles[i].hATRH4 <= 0)
            g_emaHandles[i].hATRH4 = iATR(symbol, PERIOD_H4, 14);
         if(useM15 && g_emaHandles[i].hM15 <= 0)
            g_emaHandles[i].hM15 = iMA(symbol, PERIOD_M15, emaPeriod, 0, MODE_EMA, PRICE_CLOSE);
         if(useD1 && g_emaHandles[i].hD1 <= 0)
            g_emaHandles[i].hD1 = iMA(symbol, PERIOD_D1, emaPeriod, 0, MODE_EMA, PRICE_CLOSE);
         return i;
        }

   SymbolSelect(symbol, true); // ←気配値に出す。無かったら、iMA が -1 になる

   int idx = ArraySize(g_emaHandles);
   ArrayResize(g_emaHandles, idx + 1);
   g_emaHandles[idx].symbol  = symbol;
   g_emaHandles[idx].hH4     = useH4  ? iMA(symbol, PERIOD_H4,  emaPeriod, 0, MODE_EMA, PRICE_CLOSE) : 0;
   g_emaHandles[idx].hH1     = iMA(symbol, PERIOD_H1,  emaPeriod, 0, MODE_EMA, PRICE_CLOSE);
   g_emaHandles[idx].hM15    = useM15 ? iMA(symbol, PERIOD_M15, emaPeriod, 0, MODE_EMA, PRICE_CLOSE) : 0;
   g_emaHandles[idx].hD1     = useD1  ? iMA(symbol, PERIOD_D1,  emaPeriod, 0, MODE_EMA, PRICE_CLOSE) : 0;
   g_emaHandles[idx].hATRH4  = useH4  ? iATR(symbol, PERIOD_H4, 14) : 0;
   g_emaHandlePeriod = emaPeriod;
   return idx;
  }

//+------------------------------------------------------------------+
//| 終値から、EMA を、手計算する。ハンドルは、使わない               |
//| shift = 1 なら、確定足の EMA。shift = 11 なら、11本前の EMA       |
//+------------------------------------------------------------------+
bool EMA_ValueFromClose(const string symbol, const ENUM_TIMEFRAMES tf,
                        const int emaPeriod, const int shift, double &out)
  {
   out = 0.0;
   // shift + emaPeriod + 50本分、取る。足りなければ、失敗
   int need = shift + emaPeriod + 50;
   double close[];
   ArraySetAsSeries(close, true);
   if(CopyClose(symbol, tf, 0, need, close) != need) return false;

   // 一番古いところから、EMA を、作る
   double k = 2.0 / (emaPeriod + 1.0);
   double ema = close[need - 1];
   for(int i = need - 2; i >= shift; i--)
     {
      ema = close[i] * k + ema * (1.0 - k);
      if(i == shift)
        {
         out = ema;
         return true;
        }
     }
   return false;
  }
//+------------------------------------------------------------------+
//| 1回の CopyClose で、4つの shift の EMA を、出す                  |
//| 古い関数と、答えは、同じ。軽くするためだけ                       |
//+------------------------------------------------------------------+
bool EMA_ValueFromClose_Multi(const string symbol, const ENUM_TIMEFRAMES tf,
                              const int emaPeriod,
                              const int shift1, double &out1,
                              const int shift2, double &out2,
                              const int shift3, double &out3,
                              const int shift4, double &out4)
  {
   out1 = 0.0;
   out2 = 0.0;
   out3 = 0.0;
   out4 = 0.0;

   int maxShift = shift1;
   if(shift2 > maxShift) maxShift = shift2;
   if(shift3 > maxShift) maxShift = shift3;
   if(shift4 > maxShift) maxShift = shift4;

   int minShift = shift1;
   if(shift2 < minShift) minShift = shift2;
   if(shift3 < minShift) minShift = shift3;
   if(shift4 < minShift) minShift = shift4;

   int need = maxShift + emaPeriod + 50;
   double close[];
   ArraySetAsSeries(close, true);
   if(CopyClose(symbol, tf, 0, need, close) != need) return false;

   double k = 2.0 / (emaPeriod + 1.0);
   double ema = close[need - 1];
   for(int i = need - 2; i >= minShift; i--)
     {
      ema = close[i] * k + ema * (1.0 - k);
      if(i == shift1) out1 = ema;
      if(i == shift2) out2 = ema;
      if(i == shift3) out3 = ema;
      if(i == shift4) out4 = ema;
     }
   return true;
  }
//+------------------------------------------------------------------+
int EMA_SlopeDir(const double nowVal, const double oldVal, const double eps)
  {
   if((nowVal - oldVal) > eps) return 1;
   if((oldVal - nowVal) > eps) return -1;
   return 0;
  }

//+------------------------------------------------------------------+
//| トレンド強度スコア (0-100)                                         |
//+------------------------------------------------------------------+
int EMA_TrendStrength(const int slopeShort, const int slopeMed, const int slopeLong)
  {
   double score = 0.0;
   if(slopeShort != 0) score += 50.0;
   if(slopeMed != 0 && slopeMed == slopeShort) score += 30.0;
   else if(slopeMed != 0) score += 15.0;
   if(slopeLong != 0 && slopeLong == slopeShort) score += 20.0;
   else if(slopeLong != 0) score += 10.0;
   return (int)score;
  }

//+------------------------------------------------------------------+
//| 深さスコア計算 (0-100)                                             |
//+------------------------------------------------------------------+
int EMA_DepthScore(const double price, const double emaInner, const double emaOuter)
  {
   double zoneWidth = MathAbs(emaOuter - emaInner);
   if(zoneWidth <= 0.0) return 50;
   double distFromInner = MathAbs(price - emaInner);
   double distFromOuter = MathAbs(price - emaOuter);
   double ratio = distFromInner / zoneWidth;
   if(distFromOuter < distFromInner) ratio = 1.0 - ratio;
   return (int)MathRound(MathMax(0.0, MathMin(1.0, ratio)) * 100.0);
  }

//+------------------------------------------------------------------+
//| ダイバージェンス検知                                               |
//+------------------------------------------------------------------+
int EMA_Divergence(const string symbol, const ENUM_TIMEFRAMES tf,
                    const double emaNow, const double emaOld, const int lookback)
  {
   double priceLowNow  = iLow(symbol, tf, 1);
   double priceLowOld  = iLow(symbol, tf, lookback);
   double priceHighNow = iHigh(symbol, tf, 1);
   double priceHighOld = iHigh(symbol, tf, lookback);
   if(priceLowNow <= 0.0 || priceLowOld <= 0.0) return 0;
   if(priceHighNow <= 0.0 || priceHighOld <= 0.0) return 0;
   bool priceLowerLow  = (priceLowNow < priceLowOld);
   bool emaNotLower    = (emaNow >= emaOld);
   if(priceLowerLow && emaNotLower) return 1;
   bool priceHigherHigh = (priceHighNow > priceHighOld);
   bool emaNotHigher    = (emaNow <= emaOld);
   if(priceHigherHigh && emaNotHigher) return -1;
   return 0;
  }

//+------------------------------------------------------------------+
//| 3時間足アライメントスコア (0-100)                                   |
//+------------------------------------------------------------------+
int EMA_AlignmentScore(const int slopeH4, const int slopeH1, const int slopeM15,
                        const bool useH4, const bool useM15)
  {
   int match = 0;
   int total = 1;
   if(useH4)
     {
      total++;
      if(slopeH4 != 0 && slopeH4 == slopeH1) match++;
     }
   if(useM15)
     {
      total++;
      if(slopeM15 != 0 && slopeM15 == slopeH1) match++;
     }
   if(total <= 1) return 50;
   return (match * 100) / (total - 1);
  }

//+------------------------------------------------------------------+
//| エントリー品質スコア (EQS) 0-100                                   |
//+------------------------------------------------------------------+
int EMA_EntryQualityScore(const int trendStr, const int depth,
                           const int align, const int div)
  {
   double score = trendStr * 0.40 + depth * 0.30 + align * 0.20;
   if(div != 0) score += 10.0;
   return (int)MathMin(100.0, score);
  }

//+------------------------------------------------------------------+
//| ゾーンラベル生成                                                     |
//+------------------------------------------------------------------+
string EMA_ZoneLabel(const int dir, const int depthScore)
  {
   if(dir == 0) return "";
   if(dir > 0)
     {
      if(depthScore >= 70) return "深押し";
      if(depthScore >= 40) return "押し";
      return "浅押し";
     }
   else
     {
      if(depthScore >= 70) return "深戻り";
      if(depthScore >= 40) return "戻り";
      return "浅戻り";
     }
  }

//+------------------------------------------------------------------+
//| v2.1 緩和トレンド判定                                               |
//| 3期間中2つ以上が同方向でOK (0は無視)                               |
//+------------------------------------------------------------------+
bool EMA_RelaxedTrend(const int slopeShort, const int slopeMed, const int slopeLong)
  {
   if(slopeShort == 0) return false;
   int match = 1; // slopeShortは必須で非ゼロ
   if(slopeMed == slopeShort) match++;
   if(slopeLong == slopeShort) match++;
   return (match >= 2); // 2つ以上が同方向
  }

//+------------------------------------------------------------------+
//| v2.1 緩和アライメント判定                                           |
//| H1とH4のEMA差がATR×1.5以内ならOK (完全な逆転はNG)                  |
//+------------------------------------------------------------------+
bool EMA_RelaxedAlign(const double h1Now, const double h4Now, const double atrH4,
                       const int dir)
  {
   if(atrH4 <= 0.0) return true;
   double emaDiff = h1Now - h4Now;
   double threshold = atrH4 * 1.5;
   if(dir > 0) return (emaDiff > -threshold); // H1がH4より少し下でも許容
   if(dir < 0) return (emaDiff < threshold);  // H1がH4より少し上でも許容
   return false;
  }

//+------------------------------------------------------------------+
//| 本体：H4/H1/M15(+D1) 200EMA の向きと価格位置を判定                 |
//+------------------------------------------------------------------+
bool EMA_AlignCompute(const string symbol, const int emaPeriod,
                       const int slopeBarsShort, const int slopeBarsMed, const int slopeBarsLong,
                       const bool useD1, const bool useH4, const bool useM15,
                       EMA_ALIGN_Result &r)
  {
   r.ready = false;
   r.dir = 0;
   r.emaH4 = 0.0; r.emaH1 = 0.0; r.emaM15 = 0.0; r.emaD1 = 0.0;
   r.price = 0.0;
   r.slopeH4 = 0; r.slopeH4Med = 0; r.slopeH4Long = 0;
   r.slopeH1 = 0; r.slopeM15 = 0; r.slopeD1 = 0;
   r.pricePos = 0; r.pricePosH4 = 0; r.pricePosM15 = 0;
   r.atrH4 = 0.0; r.distH4 = 0.0; r.distH1 = 0.0;
   r.depthScore = 0; r.trendStrength = 0; r.alignmentScore = 0;
   r.divergence = 0; r.eqs = 0; r.dynamicATRMult = 2.0; // v2.1: 固定2.0
   r.zoneLabel = "";

   int hi = EMA_AlignHandleIndex(symbol, emaPeriod, useD1, useH4, useM15);
   if(hi < 0) return false;

   int shiftNow  = 1;
   int shiftShort = 1 + MathMax(1, slopeBarsShort);
   int shiftMed   = 1 + MathMax(1, slopeBarsMed);
   int shiftLong  = 1 + MathMax(1, slopeBarsLong);

   double h4Now = 0.0, h4Short = 0.0, h4Med = 0.0, h4Long = 0.0;
   double h1Now = 0.0, h1Short = 0.0;
   double m15Now = 0.0, m15Short = 0.0;
   double d1Now = 0.0, d1Short = 0.0;
   double atrH4 = 0.0;

   if(useH4)
     {
      if(!EMA_ValueFromClose_Multi(symbol, PERIOD_H4, emaPeriod,
                                shiftNow, h4Now,
                                shiftShort, h4Short,
                                shiftMed, h4Med,
                                shiftLong, h4Long)) return false;
      // ATR だけは、ハンドルのまま。ATR は、1本だけだから、安定する
      if(!EMA_GetValue(g_emaHandles[hi].hATRH4, shiftNow, atrH4)) return false;
     }
 
     {
     double dummy1 = 0.0, dummy2 = 0.0;
     if(!EMA_ValueFromClose_Multi(symbol, PERIOD_H1, emaPeriod,
                                 shiftNow, h1Now,
                                 shiftShort, h1Short,
                                 shiftNow, dummy1,
                                 shiftNow, dummy2)) return false;
     }

   if(useM15)
     {
      double dummy1 = 0.0, dummy2 = 0.0;
      if(!EMA_ValueFromClose_Multi(symbol, PERIOD_M15, emaPeriod,
                                shiftNow, m15Now,
                                shiftShort, m15Short,
                                shiftNow, dummy1,
                                shiftNow, dummy2)) return false;
     }
   if(useD1)
     {
      double dummy1 = 0.0, dummy2 = 0.0;
      if(!EMA_ValueFromClose_Multi(symbol, PERIOD_D1, emaPeriod,
                                shiftNow, d1Now,
                                shiftShort, d1Short,
                                shiftNow, dummy1,
                                shiftNow, dummy2)) return false;
     }

   double close1 = iClose(symbol, PERIOD_H1, 1);
   if(close1 <= 0.0) return false;

   r.emaH4  = h4Now;
   r.emaH1  = h1Now;
   r.emaM15 = m15Now;
   r.emaD1  = d1Now;
   r.price  = close1;
   r.atrH4  = atrH4;
   r.distH4 = useH4 ? MathAbs(close1 - h4Now) : 0.0;
   r.distH1 = MathAbs(close1 - h1Now);

   double epsH4  = h4Now * 0.0001;
   double epsH1  = h1Now * 0.0001;
   double epsM15 = m15Now * 0.0001;
   double epsD1  = d1Now * 0.0001;

   r.slopeH4     = useH4 ? EMA_SlopeDir(h4Now, h4Short, epsH4) : 0;
   r.slopeH4Val  = useH4 ? (h4Now - h4Short) : 0.0; // A-3：傾きの、大きさ
   r.slopeH4Med  = useH4 ? EMA_SlopeDir(h4Now, h4Med, epsH4) : 0;
   r.slopeH4Long = useH4 ? EMA_SlopeDir(h4Now, h4Long, epsH4) : 0;
   r.slopeH1     = EMA_SlopeDir(h1Now, h1Short, epsH1);
   r.slopeM15    = useM15 ? EMA_SlopeDir(m15Now, m15Short, epsM15) : 0;
   r.slopeD1     = useD1 ? EMA_SlopeDir(d1Now, d1Short, epsD1) : 0;

   r.pricePos    = (close1 > h1Now ? 1 : (close1 < h1Now ? -1 : 0));
   r.pricePosH4  = useH4 ? (close1 > h4Now ? 1 : (close1 < h4Now ? -1 : 0)) : 0;
   r.pricePosM15 = useM15 ? (close1 > m15Now ? 1 : (close1 < m15Now ? -1 : 0)) : 0;

   // --- 日足フィルター ---
   if(useD1)
     {
      int trendSlope = useH4 ? r.slopeH4 : r.slopeH1;
      if(trendSlope != 0 && r.slopeD1 != 0 && r.slopeD1 != trendSlope)
        {
         r.ready = true;
         return true;
        }
     }

   // --- H4を使わない場合のフォールバック ---
   if(!useH4)
     {
      if(r.slopeH1 > 0 && r.pricePos < 0)
        {
         r.dir = 1;
         r.depthScore = EMA_DepthScore(close1, h1Now, h1Now * 0.999);
        }
      else if(r.slopeH1 < 0 && r.pricePos > 0)
        {
         r.dir = -1;
         r.depthScore = EMA_DepthScore(close1, h1Now, h1Now * 1.001);
        }
      r.trendStrength = EMA_TrendStrength(r.slopeH1, r.slopeH1, 0);
      r.alignmentScore = 50;
      r.eqs = EMA_EntryQualityScore(r.trendStrength, r.depthScore, r.alignmentScore, 0);
      r.ready = true;
      return true;
     }

   // --- v2.1 緩和条件 ---
   // 買い（押し目）: 上向きチェックを追加
   bool buyTrend = (r.slopeH4 > 0) && EMA_RelaxedTrend(r.slopeH4, r.slopeH4Med, r.slopeH4Long);
   bool buyAlign = EMA_RelaxedAlign(h1Now, h4Now, atrH4, 1);
   bool buyZone  = (r.pricePosH4 >= 0 && r.pricePos <= 0); // v2.1: >= と <= で境界許容
   bool buyDist  = (atrH4 > 0.0 && r.distH4 < atrH4 * 2.0); // v2.1: 2.0倍に緩和

   // 売り（戻り）
   bool sellTrend = (r.slopeH4 < 0) && EMA_RelaxedTrend(r.slopeH4, r.slopeH4Med, r.slopeH4Long);
   bool sellAlign = EMA_RelaxedAlign(h1Now, h4Now, atrH4, -1);
   bool sellZone  = (r.pricePosH4 <= 0 && r.pricePos >= 0); // v2.1: 境界許容
   bool sellDist  = (atrH4 > 0.0 && r.distH4 < atrH4 * 2.0); // v2.1: 2.0倍に緩和

   if(buyTrend && buyAlign && buyZone && buyDist)
     {
      r.dir = 1;
      r.depthScore = EMA_DepthScore(close1, h4Now, h1Now);
     }
   else if(sellTrend && sellAlign && sellZone && sellDist)
     {
      r.dir = -1;
      r.depthScore = EMA_DepthScore(close1, h1Now, h4Now);
     }

   // --- スコア計算 ---
   r.trendStrength    = EMA_TrendStrength(r.slopeH4, r.slopeH4Med, r.slopeH4Long);
   r.alignmentScore   = EMA_AlignmentScore(r.slopeH4, r.slopeH1, r.slopeM15, useH4, useM15);
   r.divergence       = useH4 ? EMA_Divergence(symbol, PERIOD_H4, h4Now, h4Short, slopeBarsShort) : 0;
   r.eqs              = EMA_EntryQualityScore(r.trendStrength, r.depthScore, r.alignmentScore, r.divergence);
   r.zoneLabel        = EMA_ZoneLabel(r.dir, r.depthScore);

   r.ready = true;
   return true;
  }

//+------------------------------------------------------------------+
string EMA_AlignFeat(const EMA_ALIGN_Result &r)
  {
   return StringFormat("ema_dir=%d;depth=%d;trend=%d;align=%d;div=%d;eqs=%d;zone=%s;atrMult=%.2f;slopeH4=%d;slopeH4Med=%d;slopeH4Long=%d;slopeH1=%d;slopeM15=%d;slopeD1=%d;pricePos=%d;pricePosH4=%d;pricePosM15=%d;emaH4=%.5f;emaH1=%.5f;emaM15=%.5f;price=%.5f;atrH4=%.5f;distH4=%.5f",
                       r.dir, r.depthScore, r.trendStrength, r.alignmentScore, r.divergence, r.eqs, r.zoneLabel, r.dynamicATRMult,
                       r.slopeH4, r.slopeH4Med, r.slopeH4Long, r.slopeH1, r.slopeM15, r.slopeD1,
                       r.pricePos, r.pricePosH4, r.pricePosM15, r.emaH4, r.emaH1, r.emaM15, r.price, r.atrH4, r.distH4);
  }

//+------------------------------------------------------------------+
// 押し目買い % / 戻り売り % を計算する（EMAだけ）
// push = 押し目買い %、pull = 戻り売り %
// 50 / 50 = 分からない・見送り。勝率ではない
bool EMA_PullbackPct(const string symbol,
                     const ENUM_TIMEFRAMES tfTrend, // H4
                     const ENUM_TIMEFRAMES tfPull,  // H1
                     double &pushPct, double &pullPct)
  {
   pushPct = 50.0;
   pullPct = 50.0;

   // すでにあるハンドルを使う。毎回作り直さない
   int hi = EMA_AlignHandleIndex(symbol, 200, false, true, false);
   if(hi < 0) return false;
   int hTrend = g_emaHandles[hi].hH4;
   int hPull  = g_emaHandles[hi].hH1;
   int hAtr   = g_emaHandles[hi].hATRH4;
   if(hTrend <= 0 || hPull <= 0 || hAtr <= 0) return false;

   double emaTrendNow[1], emaTrendOld[1];
   double emaPullNow[1];
   double atrBuf[1];
   double closeTrend[1], closePull[1];

   // 確定足（1本目）で揃える。H4の200EMAは1本目と11本前（1本目から10本前）
   if(CopyBuffer(hTrend, 0, 1, 1, emaTrendNow) != 1 ||
      CopyBuffer(hTrend, 0, 11, 1, emaTrendOld) != 1 ||
      CopyBuffer(hPull, 0, 1, 1, emaPullNow) != 1 ||
      CopyBuffer(hAtr, 0, 1, 1, atrBuf) != 1)
     {
      return false;
     }

   // 終値（1本目）
   closeTrend[0] = iClose(symbol, tfTrend, 1);
   closePull[0]  = iClose(symbol, tfPull, 1);
   if(closeTrend[0] <= 0.0 || closePull[0] <= 0.0)
     {
      return false;
     }

   double atr = atrBuf[0];
   if(atr <= 0.0) return false;

   // 50からスタート。ここから足し引きする
   double score = 50.0;

   // 1. H4の200EMAの向き
   double slope = (emaTrendNow[0] - emaTrendOld[0]) / atr; // ATRで割って、銘柄・時間足で比べられるようにする
   if(slope > 0.5)       score += 20.0; // 上向きが強い
   else if(slope > 0.1)  score += 10.0; // 上向きが弱い
   else if(slope < -0.5) score -= 20.0; // 下向きが強い
   else if(slope < -0.1) score -= 10.0; // 下向きが弱い
   // 横ばいなら、そのまま（50に近づく）

   // 2. 価格とH4 200EMAの位置
   double distTrend = (closeTrend[0] - emaTrendNow[0]) / atr;
   if(distTrend > 0.0) score += 10.0; // H4のEMAの上
   else                score -= 10.0; // H4のEMAの下

   // 3. H1の押し目 / 戻り
   double distPull = (closePull[0] - emaPullNow[0]) / atr;
   // H4が上で、H1がEMAの下に潜る → 押し目買い
   if(distTrend > 0.0 && distPull < 0.0) score += 15.0;
   // H4が下で、H1がEMAの上に顔を出す → 戻り売り
   if(distTrend < 0.0 && distPull > 0.0) score -= 15.0;

   // 4. 200EMAからの距離
   double ad = MathAbs(distTrend);
   if(ad > 3.0)      score += 0.0; // 遠すぎる → もう押し目じゃない。足さない（50に寄る）
   else if(ad > 1.5) score += 0.0; // ちょっと遠い
   else if(ad > 0.5) score += 5.0; // ちょうどいい押し目 / 戻り
   else              score += 0.0; // 張り付いてる → 分からない

   // H4とH1が割れてたら、50に寄せる（分からない）
   if((distTrend > 0.0 && distPull < -1.0) || (distTrend < 0.0 && distPull > 1.0))
     {
      // 割れが大きいほど、50に寄せる
      // 今はそのまま。上の +15 / -15 で、すでに割れを表してるから
     }

   // 5〜95に収める。0や100にはしない（絶対はないから）
   if(score < 5.0)  score = 5.0;
   if(score > 95.0) score = 95.0;

   pushPct = score;        // 押し目買い %
   pullPct = 100.0 - score; // 戻り売り %
   return true;
  }
//+------------------------------------------------------------------+
// 押し目買い % / 戻り売り % を、もう計算済みの EMA結果から出す
// 新しく iMA を作らない。だから失敗しない
bool EMA_PullbackPctFromAlign(const EMA_ALIGN_Result &r, double &pushPct, double &pullPct)
  {
   pushPct = 50.0;
   pullPct = 50.0;
   if(!r.ready) return false;
   if(r.atrH4 <= 0.0) return false;

   double score = 50.0;

   // 1. H4の200EMAの向き（もう計算済みの slopeH4 を使う）
   if(r.slopeH4 > 0)      score += 20.0;
   else if(r.slopeH4 < 0) score -= 20.0;

   // 2. 価格とH4 200EMAの位置（もう計算済みの pricePosH4 を使う）
   if(r.pricePosH4 > 0)      score += 10.0; // H4のEMAの上
   else if(r.pricePosH4 < 0) score -= 10.0; // H4のEMAの下

   // 3. H1の押し目 / 戻り（もう計算済みの pricePos を使う）
   // H4の上で、H1がEMAの下 → 押し目買い
   if(r.pricePosH4 > 0 && r.pricePos < 0) score += 15.0;
   // H4の下で、H1がEMAの上 → 戻り売り
   if(r.pricePosH4 < 0 && r.pricePos > 0) score -= 15.0;

   // 4. 200EMAからの距離（もう計算済みの distH4 / atrH4 を使う）
   double ad = (r.atrH4 > 0.0) ? (r.distH4 / r.atrH4) : 99.0;
   if(ad <= 1.5 && ad >= 0.3) score += 5.0; // ちょうどいい押し目 / 戻り

   // 5〜95に収める
   if(score < 5.0)  score = 5.0;
   if(score > 95.0) score = 95.0;

   pushPct = score;
   pullPct = 100.0 - score;
   return true;
  }