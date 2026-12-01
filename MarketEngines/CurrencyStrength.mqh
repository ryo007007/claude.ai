//+------------------------------------------------------------------+
//| CurrencyStrength.mqh - B案 H1 200EMA順位                        |
//| 言葉だけの仕様 30.14 の、最初の1つ。Bだけ。Dなし。差なし。    |
//+------------------------------------------------------------------+
#ifndef CURRENCY_STRENGTH_MQH
#define CURRENCY_STRENGTH_MQH

class CCurrencyStrength
{
private:
   string m_currencies[8];
   double m_score[8]; // 0〜100。B案：200EMAより上にあるペアの割合
   int    m_rank[8];  // 0が1位
   bool   m_ready;

public:
   CCurrencyStrength(void) { m_ready=false; ArrayInitialize(m_score, 0.0); }

   // 8通貨固定。USD EUR JPY GBP AUD NZD CHF CAD
   void InitCurrencies(void)
   {
      m_currencies[0]="USD"; m_currencies[1]="EUR";
      m_currencies[2]="JPY"; m_currencies[3]="GBP";
      m_currencies[4]="AUD"; m_currencies[5]="NZD";
      m_currencies[6]="CHF"; m_currencies[7]="CAD";
   }

   // symbol例: "EURUSD", "USDJPY"
   // H1の価格とH1の200EMAを渡すだけ。計算はここではしない。
   // price > ema200 なら、その通貨ペアで強い方に +1
   void AddPairResult(const string base, const string quote,
                      const double price_base_quote, const double ema200)
   {
      int bi = FindCurrency(base);
      int qi = FindCurrency(quote);
      if(bi<0 || qi<0) return;
      if(price_base_quote > ema200)
      {
         // baseがquoteより上 = baseが強い
         m_score[bi] += 1.0;
      }
      else
      {
         m_score[qi] += 1.0;
      }
   }

   void Finalize(void)
   {
      // 7ペア中、何勝か → 0〜100に直す
      for(int i=0;i<8;i++)
         m_score[i] = m_score[i] / 7.0 * 100.0;
      // 順位を決める。単純なバブルソートでいい。8個だけだから。
      for(int i=0;i<8;i++) m_rank[i]=i;
      for(int i=0;i<8;i++)
         for(int j=i+1;j<8;j++)
            if(m_score[m_rank[j]] > m_score[m_rank[i]])
            {
               int tmp=m_rank[i]; m_rank[i]=m_rank[j]; m_rank[j]=tmp;
            }
      m_ready=true;
   }

   void Reset(void)
   {
      ArrayInitialize(m_score, 0.0);
      m_ready=false;
   }

   bool IsReady(void) const { return m_ready; }
   string GetCurrency(const int rank_pos) const { return m_currencies[m_rank[rank_pos]]; }
   double GetScoreByRank(const int rank_pos) const { return m_score[m_rank[rank_pos]]; }
   double GetScoreByCurrency(const string cur) const
   {
      int i=FindCurrency(cur);
      if(i<0) return 0.0;
      return m_score[i];
   }

private:
   int FindCurrency(const string cur) const
   {
      for(int i=0;i<8;i++)
         if(m_currencies[i]==cur) return i;
      return -1;
   }
};

#endif