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
   double m_count[8];  // 何ペア分、比べたか
   double m_prevScore[8]; // A-2：1回前の、スコア。差の広がりを、比べるため
   bool   m_hasPrev;      // A-2：前のスコアが、あるか。最初は、ない
   datetime m_lastBarTime; // A-2：前に、保存したときの、H1の、足の、時間
   int    m_rank[8];  // 0が1位
   bool   m_ready;

public:
   CCurrencyStrength(void) { m_ready=false; m_hasPrev=false; m_lastBarTime=0; ArrayInitialize(m_score, 0.0); ArrayInitialize(m_count, 0); ArrayInitialize(m_prevScore, 50.0); }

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
                      const double price_base_quote, const double ema200,
                      const double atr)
   {
      int bi = FindCurrency(base);
      int qi = FindCurrency(quote);
      if(bi<0 || qi<0) return;

      double w = 1.0;
      if(atr > 0.0)
        {
         double d = MathAbs(price_base_quote - ema200) / atr;
         if(d > 2.0) d = 2.0;
         w = d / 2.0;
         if(w < 0.05) w = 0.05;
        }

      if(price_base_quote > ema200)
         m_score[bi] += w;
      else
         m_score[qi] += w;

      // 分母も、重みにする。両方に、足す
      m_count[bi] += w;
      m_count[qi] += w;
   }

   void Finalize(void)
   {
      // 何ペア、比べたかで、割る。0ペアは、真ん中 50
      for(int i=0;i<8;i++)
        {
         if(m_count[i] > 0)
            m_score[i] = m_score[i] / (double)m_count[i] * 100.0;
         else
            m_score[i] = 50.0;
        }        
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

      void Reset(const datetime barTime)
   {
      // 足が、変わったときだけ、前のスコアを、保存する
      // 同じ足なら、前のスコアは、そのまま
      if(m_ready && barTime != m_lastBarTime)
        {
         for(int i = 0; i < 8; i++) m_prevScore[i] = m_score[i];
         m_hasPrev = true;
         m_lastBarTime = barTime;
        }
      // 初めての、足のときも、時間を、覚える
      if(m_lastBarTime == 0) m_lastBarTime = barTime;
      ArrayInitialize(m_score, 0.0);
      ArrayInitialize(m_count, 0);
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
   // A-2：差の、広がり。絶対値で、比べる
   // 例：+60 → +65 = +5、-60 → -65 = +5。どっちも、広がった
   double GetDiffChange(const string base, const string quote) const
   {
      if(!m_hasPrev) return 0.0;
      int bi = FindCurrency(base);
      int qi = FindCurrency(quote);
      if(bi < 0 || qi < 0) return 0.0;
      double nowDiff = m_score[bi] - m_score[qi];
      double prevDiff = m_prevScore[bi] - m_prevScore[qi];
      return MathAbs(nowDiff) - MathAbs(prevDiff);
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