//+------------------------------------------------------------------+
//| PivotEngine.mqh - 週足 / 日足 Pivot                              |
//| 仕様：CCompression_Specification_BB_Pivot.md                      |
//| ・週足 Pivotは、週が変わるまで同じ値                               |
//| ・日足 Pivotは、日が変わるまで同じ値                               |
//| ・P / S1 / S2 / R1 / R2 の5本だけ。S3 / R3 は出さない            |
//+------------------------------------------------------------------+
#property strict

struct PIVOT_Result
  {
   bool   ready;
   // 週足
   double wP, wR1, wR2, wS1, wS2;
   // 日足
   double dP, dR1, dR2, dS1, dS2;
  };

// 前の週 / 前の日の、高値・安値・終値から Pivot を作る
bool PIVOT_Compute(const string sym, PIVOT_Result &out)
  {
   ZeroMemory(out);

   // 日足：1本前 = 前日
   double dHigh = iHigh(sym, PERIOD_D1, 1);
   double dLow  = iLow(sym, PERIOD_D1, 1);
   double dClose = iClose(sym, PERIOD_D1, 1);
   if(dHigh <= 0.0 || dLow <= 0.0 || dClose <= 0.0)
      return false;

   out.dP  = (dHigh + dLow + dClose) / 3.0;
   out.dR1 = 2.0 * out.dP - dLow;
   out.dS1 = 2.0 * out.dP - dHigh;
   out.dR2 = out.dP + (dHigh - dLow);
   out.dS2 = out.dP - (dHigh - dLow);

   // 週足：1本前 = 前週
   double wHigh = iHigh(sym, PERIOD_W1, 1);
   double wLow  = iLow(sym, PERIOD_W1, 1);
   double wClose = iClose(sym, PERIOD_W1, 1);
   if(wHigh <= 0.0 || wLow <= 0.0 || wClose <= 0.0)
      return false;

   out.wP  = (wHigh + wLow + wClose) / 3.0;
   out.wR1 = 2.0 * out.wP - wLow;
   out.wS1 = 2.0 * out.wP - wHigh;
   out.wR2 = out.wP + (wHigh - wLow);
   out.wS2 = out.wP - (wHigh - wLow);

   out.ready = true;
   return true;
  }

// 一番近い Pivotラインまでの距離 ÷ ATR を返す
// 戻り値：0.5以下なら「近い」。-1なら計算できていない
double PIVOT_NearestDistATR(const PIVOT_Result &p, const double price, const double atr)
  {
   if(!p.ready || atr <= 0.0 || price <= 0.0)
      return -1.0;
   double best = -1.0;
   double lv[10];
   lv[0] = p.wP; lv[1] = p.wR1; lv[2] = p.wR2; lv[3] = p.wS1; lv[4] = p.wS2;
   lv[5] = p.dP; lv[6] = p.dR1; lv[7] = p.dR2; lv[8] = p.dS1; lv[9] = p.dS2;
   for(int k = 0; k < 10; k++)
     {
      if(lv[k] <= 0.0) continue;
      double d = MathAbs(price - lv[k]) / atr;
      if(best < 0.0 || d < best)
         best = d;
     }
   return best;
  }

// 週足と日足が重なっているか
// 週足のどれかと、日足のどれかが、0.5ATR以内なら重なり
bool PIVOT_IsOverlap(const PIVOT_Result &p, const double atr)
  {
   if(!p.ready || atr <= 0.0)
      return false;
   double wLv[5];
   wLv[0] = p.wP; wLv[1] = p.wR1; wLv[2] = p.wR2; wLv[3] = p.wS1; wLv[4] = p.wS2;
   double dLv[5];
   dLv[0] = p.dP; dLv[1] = p.dR1; dLv[2] = p.dR2; dLv[3] = p.dS1; dLv[4] = p.dS2;
   for(int a = 0; a < 5; a++)
      for(int b = 0; b < 5; b++)
         if(wLv[a] > 0.0 && dLv[b] > 0.0 && MathAbs(wLv[a] - dLv[b]) / atr <= 0.5)
            return true;
   return false;
  }