//+------------------------------------------------------------------+
//|                                     CCompression_Scanner.mq5      |
//|  複数通貨ペア × 複数時間足のCCompression状態を一覧表示するスキャナー |
//|                                                                    |
//|  ・Compression状態(NORMAL以外)の銘柄/時間足のみ表示                |
//|  ・圧縮が強い順(TRANSITION優先 → Score降順)にソート                |
//|  ・行をクリックするとその通貨ペア・時間足にチャートが切り替わる    |
//|  ・TRANSITION表示保持・急変検知・事後計測・ログ記録完全対応        |
//|  ・TRANSITIONランキング＋累積実績統計＋だまし判定対応 (v1.52)      |
//+------------------------------------------------------------------+
#property copyright "CCompression scanner"
#property version   "1.52"
#property indicator_chart_window
#property indicator_plots 0

//---------------- ① まず：#include をすべて上に集約 ----------------
#include "MarketEngines/CCompression.mqh"        // 圧縮検出エンジン
#include "MarketEngines/SuddenMoveDetector.mqh"  // 急変検知エンジン
#include "MarketEngines/SignalAlert.mqh"         // アラートエンジン
#include "MarketEngines/SignalLogger.mqh"        // 結果記録エンジン
#include "MarketEngines/EventTimeEngine.mqh"       // 指標発表・市場開場エンジン
#include "MarketEngines/RelatedPairEngine.mqh"     // 関連通貨エンジン(予兆スコア)
#include "MarketEngines/TDSequentialEngine.mqh"    // TDシーケンシャルエンジン
#include "MarketEngines/WolfeWaveEngine.mqh"        // ウォルフ波動エンジン
#include "MarketEngines/IchimokuEngine.mqh"          // 一目均衡表エンジン
#include "MarketEngines/WickDetector.mqh"        // 髭検知エンジン（追加）
#include "MarketEngines/HarmonicPatternEngine.mqh" // ハーモニックパターンエンジン（追加）
#include "MarketEngines/EMAAlignmentEngine.mqh" // EMAアライメント（押し目/戻り）
#include "MarketEngines/VolumeEngine.mqh"          // 出来高エンジン
#include "MarketEngines/TTMSqueezeEngine.mqh"      // TTM Squeezeエンジン（追加）
#include "MarketEngines/RSIDivergenceEngine.mqh"     // RSIダイバージェンスエンジン（追加）
#include "MarketEngines/SupertrendEngine.mqh"    // Supertrendエンジン（追加）
#include "MarketEngines/DonchianEngine.mqh"      // Donchianエンジン（追加）
#include "MarketEngines/AIPredictorEngine.mqh"
#include "MarketEngines/AIPredictorTrainer.mqh"
#include "MarketEngines/CExitZoneRRFilter.mqh"
#include "MarketEngines/CurrencyStrength.mqh"
#include "MarketEngines/PivotEngine.mqh"  // Pivotエンジン

//---------------- 入力パラメタ ----------------
input string InpSymbols = "USDJPY,EURUSD,GBPUSD,AUDUSD,NZDUSD,USDCAD,USDCHF,EURJPY,GBPJPY,AUDJPY,NZDJPY,CADJPY,CHFJPY,EURGBP,GBPCHF,EURCAD,EURCHF,AUDNZD,CADCHF,AUDCHF,GBPCAD,AUDCAD,EURAUD,GBPAUD,EURNZD,NZDCHF,GOLD,BTCUSD,US30Cash,Nasdaq";

input group "=== 監視する時間足 ==="
input bool ScanD1  = false;  // 日足
input bool ScanH4  = true;  // 4時間足
input bool ScanH1  = true;  // 1時間足
input bool ScanM30 = true;  // 30分足
input bool ScanM15 = true;  // 15分足
input bool ScanM5  = true;  // 5分足（銘柄が多く重い場合はOFF）
input bool ScanM1  = false; // 1分足（同上）

input group "=== 表示設定 ==="
input int  PanelX           = 10;   // パネルX座標
input int  PanelY           = 20;   // パネルY座標
input int  MaxRows          = 40;   // 最大表示行数
input int  RefreshSeconds   = 2;    // 再計算の最小間隔(秒)
input bool OpenInNewChart   = false; // trueなら新規チャート、falseなら現在のチャートを切替

input group "=== TRANSITION表示保持・事後計測設定 ==="
input int    InpTransitionDisplayHoldBars = 3;  // 実際の状態が戻ってもTRANSITION表示を維持する本数
input bool   InpEnableOutcomeJudge        = true; // TRANSITION後の値動きを事後判定する
input int    InpTransitionMeasureBars     = 12; // 追跡する確定足の本数
input double InpOutcomeATRMultiplier      = 0.50; // ブレイク判定のATR倍率

input group "=== TRANSITIONランキング(過去実績) ==="
input bool   InpEnableTransitionRanking = true; // TRANSITION候補を実績込みで順位付け
input int    InpRankingMinSamples       = 5;    // 実績補正を十分に反映する最低サンプル数
input double InpRankingHistoryWeight    = 3.0;  // 過去実績の影響度

input group "=== 検証パネル(結果記録の集計) ==="
input bool ShowStatsPanel  = true;   // 起動時に検証パネルを表示する(ボタンで随時切替可)
input int  StatsX          = 130;     // 右上からのX距離
input int  StatsY          = 20;     // 右上からのY距離

input group "=== 予兆スコア・指標の表示 ==="
input bool ShowImminenceInList = true;   // 一覧に予兆スコア(%)を表示する
input bool ShowEventInList     = true;   // 一覧に次の指標・開場までの時間を表示する
input bool SortByImminence     = false;  // trueなら、圧縮表示を予兆スコアの高い順に並べる(falseは圧縮Score順)

input group "=== 解説パネル(現在のチャートの通貨・時間足) ==="
input bool ShowDetailPanel = true;               // 解説パネルを表示する
input ENUM_BASE_CORNER DetailCorner = CORNER_RIGHT_LOWER; // 表示する隅（右下隅基準）
input int  DetailX         = 10;                 // 右端から10ピクセルの位置（さらに左に配置）
input int  DetailY         = 20;                 // 下から20ピクセルの位置

input group "=== 表示する最低状態 ==="
input bool ShowCompression       = true; // COMPRESSION以上を表示
input bool ShowOnlyStrongOrAbove = false; // trueならSTRONG COMPRESSION以上のみ表示
input bool ShowTransition        = true; // TRANSITION(圧縮解除中)を表示

input group "=== EMAアライメントv2.0(押し目/戻り) ==="
input bool InpEMAAlignEnable    = true;  // EMAアライメントを使う
input int  InpEMAAlignPeriod    = 200;   // EMA期間
input int  InpEMAAlignSlopeBarsShort = 10; // 短期スロープ: 何本前と比較 (v2.0)
input int  InpEMAAlignSlopeBarsMed   = 20; // 中期スロープ: 何本前と比較 (v2.0)
input int  InpEMAAlignSlopeBarsLong  = 30; // 長期スロープ: 何本前と比較 (v2.0)
input bool InpEMAAlignUseD1     = false; // 日足200EMAも条件に入れる
input bool InpEMAAlignUseH4     = true;  // 4時間足200EMAも条件に入れる
input bool InpEMAAlignUseM15    = true;  // 15分足200EMAもアライメントに使う (v2.0)
input bool InpEMAAlignShowEQS   = true;  // 行表示にEQS(エントリー品質スコア)を表示 (v2.0)
input bool InpEMAAlignShowZone  = true;  // 行表示にゾーンラベルを表示 (v2.0)
input bool InpEMAAlignShowDivergence = true; // ダイバージェンス検出を表示 (v2.0)

input group "=== H4 200EMA 方向フィルター (A1) ==="
input bool   InpH4EMA_DirectionFilter = false; // true=上は買いのみ / 下は売りのみ。false=今まで通り
input double InpH4EMA_FilterBandATR   = 0.2;   // 幅 = H4 ATR × この数字。0.1=狭い / 0.2=普通 / 0.3=広い

input group "=== BB / Pivot 表示 ==="
input bool InpBB_Show200 = true;   // Aボタン：BB200 を出す
input bool InpBB_Show20 = false;   // Aボタン：BB20 を出す
input int  InpBB_Dev = 2;          // BBの偏差
input bool InpPivot_Weekly = true; // Bボタン：週足Pivot を出す
input bool InpPivot_Daily = false; // Bボタン：日足Pivot を出す
input ENUM_TIMEFRAMES InpPivotWeekly_MaxTF = PERIOD_H4; // 週足Pivotを出す最大の時間足。H4以下だけ
input ENUM_TIMEFRAMES InpPivotDaily_MaxTF = PERIOD_H1;  // 日足Pivotを出す最大の時間足。H1以下だけ


input group "=== H4 レンジ判定 (A-3) ==="
input double InpH4Range_SlopeStrong = 0.3; // 強いレンジ：傾きが、これ以下
input double InpH4Range_DistStrong  = 0.5; // 強いレンジ：距離が、これ以下
input double InpH4Range_SlopeWarn   = 0.6; // レンジ注意：傾きが、これ以下
input double InpH4Range_DistWarn    = 1.0; // レンジ注意：距離が、これ以下

input group "=== 急変検知との連携 ==="
input bool UseSpikeOverride  = true;  // 急変を検知したら圧縮表示を解除して「急変」として示する
input int  SpikeHoldBars     = 3;     // 急変表示を保持する本数(その時間足の本数)
input bool SpikeShowAlways   = false; // trueなら圧縮中でない行の急変も表示(falseは圧縮中の行のみ対象)
input bool UseSpikeV2        = true;  // 精度改善版(V2)の急変判定を使う(falseなら従来のV1)
input color SpikeUpColor     = clrLime;      // 急変(上昇)の表示色
input color SpikeDownColor   = clrDeepPink;  // 急変(下落)の表示色

input group "=== 髭（WICK）検知 ==="
input bool   UseWickDetector  = true;    // 髭検知を有効にする
input double WickRangeMult    = 3.0;     // 値幅倍率閾値（中央値の何倍か）
input double WickMinRatio     = 0.60;    // 髭割合閾値（0.50=50%, 0.60=60%）
input bool   WickScanM1       = true;    // 1分足も髭検知対象にする（圧縮監視とは独立）
input int    WickMaxHistory   = 30;      // 髭検知履歴の最大保持件数
input int    WickLookbackBars = 100;     // 再起動時に遡る足数
input bool   WickAlertOn      = true;    // 髭検知時にアラートを出す

input group "=== 髭検知 強調表示 ==="
input bool   WickHighlightEnable = true;      // 髭検知足をチャート上で強調表示する
input color  WickHighlightColor  = clrYellow; // 強調表示の色
input int    WickHighlightWidth  = 5;         // 強調表示の枠線太さ

input group "=== 髭検知 強調クリアボタン位置 ==="
input int    WickBtnX = 100;  // ボタンX（右下隅からの距離。大きいほど左）
input int    WickBtnY = 10;   // ボタンY（右下隅からの距離。大きいほど上）

// input group "=== Exit Zone RRフィルタ (CExitZoneRRFilter.mqh 準拠・表示のみ) ==="
// ・Inp_RR_Min       : 表示する最低RR(リスク1:リワードN)。スキャルピング=1.0 / デイトレ=2.0目安。RR不足や計算不可は非表示(RR_HIDDEN)
// ・Inp_RR_Highlight : 強調(RR_HIGHLIGHT)とするRR基準値(リスク1:3以上)
// ・Inp_RR_Star      : ★★強調(RR_STAR)とするRR基準値(リスク1:4以上 / 表示例: "RR 1:4.2 ★★")
// ※実体の input 宣言は MarketEngines/CExitZoneRRFilter.mqh 側にあるため、重複宣言しないこと

//---------------- ② その後にグローバル変数（型定義はすべてインクルード済み） ----------------
string          g_symbols[];
int             g_symbolCount = 0;
ENUM_TIMEFRAMES g_tfList[];
int             g_tfCount = 0;

CCOMP_Instance  g_scan[];     // symbolCount * tfCount 分のインスタンス
int             g_scanTotal = 0;

// 現在表示中の行がどの(symbol, tf)に対応するか（クリック処理用）
string          g_rowSymbol[];
ENUM_TIMEFRAMES g_rowTF[];
int             g_rowCount = 0;

// (通貨ペア×時間足)ごとの急変状態
datetime        g_spikeUntil[];
bool            g_spikeUp[];
double          g_spikeRatio[];
double          g_spikeZ[];
bool            g_suppressed[];

// 画面のON/OFF状態
bool            g_logOn      = true;
bool            g_statsOn    = true;
int             g_filterMode = 0; // 0=全部 1=発射 2=急変 3=超圧 4=強圧 5=圧縮
int             g_page = 0; // 0=1ページ目、1=2ページ目...
// 縦ボタン：右端パネルの位置。ドラッグで動かしたら、ここに覚える
// X = 右端からの距離。大きいほど左に寄る
// Y = 上端からの距離。大きいほど下に寄る
int             g_btnPanelX = 10;
int             g_btnPanelY = 20;
bool            g_returnComp[]; // 発射→戻り圧縮か。true=発射から戻ってきた強圧・超圧
int             g_returnCompBars[]; // 戻り圧縮を、あと何本残すか

// 予兆スコア計算用
int             g_immScore[];
bool            g_immAct[];
bool            g_immUp[];

// TDシーケンシャル、ウォルフ、一目、ハーモニック、出来高、TTM結果、RSI、Supertrend、Donchian、AI
TDS_Result      g_td[];
datetime        g_tdBar[];
WLF_Result      g_wlf[];
datetime        g_wlfBar[];
ICH_Result      g_ich[];
datetime        g_ichBar[];
HARM_Result     g_harm[];
datetime        g_harmBar[];
VOL_Result      g_vol[];
TTM_Result      g_ttm[];                     // TTM Squeeze結果 (追加)
RSI_Result      g_rsi[];                     // RSIダイバージェンス結果（追加）
ST_Result       g_st[];                      // Supertrend結果（追加）
DON_Result      g_don[];                     // Donchian結果（追加）
HARM_DRAW_MODE  g_harmDrawMode = HARM_DRAW_FULL; // ハーモニック 描画モード
EMA_ALIGN_Result g_emaAlign[];                   // symbolごのEMAアライメント結果
int g_h4FilterState[]; // H4フィルターの状態。1=買いのみ / -1=売りのみ / 0=なし(全部消す)
int g_h4EMAHandle = INVALID_HANDLE; // EMA OFFでも、H4 200EMAだけ、見るため
int g_h4ATRHandle = INVALID_HANDLE; // A-3：EMA OFFでも、H4 ATRだけ、見るため
int    g_h4RangeState[];     // A-3：2=強いレンジ / 1=レンジ注意 / 0=トレンド
double g_h4RangeSlopeNorm[]; // A-3：傾き ÷ H4 ATR
double g_h4RangeDistNorm[];  // A-3：距離 ÷ H4 ATR
int    g_h4RangeDir[];       // A-3：トレンドの、向き。1=上昇 / -1=下降 / 0=横ばい
double g_h4EMA_Prev = 0.0; // 10本前の、200EMA
CCurrencyStrength g_strength; // 30.14 B案 H1 200EMA順位
PIVOT_Result g_pivot[]; // BB/Pivot：通貨ごとのPivot計算結果
datetime g_pivotBarTime = 0; // Pivotキャッシュ：最後に計算した足の時間
string g_pivotCacheSymbol = ""; // Pivotキャッシュ：最後に計算した通貨
ENUM_TIMEFRAMES g_pivotCacheTF = PERIOD_CURRENT; // Pivotキャッシュ：最後に計算した時間足
bool g_bbOn = true;    // Aボタン：BB表示 ON/OFF
bool g_pivotOn = true; // Bボタン：Pivot表示 ON/OFF
int g_h1EMAHandles[]; // 30.14 修正：H1 200EMAのハンドルを使い回す
int g_h1ATRHandles[]; // A-1：H1 ATR14のハンドルを使い回す
// AI用グローバル変数は AI_Integration_Patch.mqh 側で宣言する
// ここで宣言すると二重定義エラーになるので、ここでは宣言しない
#include "MarketEngines/ExitZoneEngine.mqh"
#include "MarketEngines/AI_Integration_Patch.mqh"

EXIT_Result g_exit;   // 損切り・利確ゾーン結果

//--- TRANSITION表示保持・事後計測用
int             g_transitionHoldRemaining[];
bool            g_hasUpdatedSinceInit[];
datetime        g_lastTransitionLogBar[];

struct CCOMP_VerificationEvent
  {
   bool     active;
   datetime startTime;
   double   startPrice;
   double   maxHigh;
   double   minLow;
   int      barsElapsed;
   int      startScore;
   double   startATR;
   int      hitDir;      // 0=未到達, 1=上方到達済, -1=下方到達済
   bool     reverted;    // 到達後に開始開始価格まで戻ったか
  };
CCOMP_VerificationEvent g_verification[];
string          g_lastOutcome[];
datetime        g_lastOutcomeTime[];

//--- 髭検知用
ENUM_TIMEFRAMES g_wickTfList[];
int             g_wickTfCount = 0;

struct WICK_HistoryItem
{
   string          symbol;
   ENUM_TIMEFRAMES tf;
   datetime        barTime;
   bool            isUpper;
   double          wickRatio;
   double          multiplier;
};
WICK_HistoryItem  g_wickHistory[];
int               g_wickHistoryCount = 0;

bool            g_wickHL_On = true;
datetime        g_baseBar[];

string JSTSessionCode();
int H4RangeUpdate(const int si);
void DrawDetailPanel();
void DrawStatsPanel();
void DrawWickPanel();
void DrawWickHighlights();
void DrawWolfeChart();
void DrawHarmonicChart();
void JudgeAndFinishTransition(const int i);

//+------------------------------------------------------------------+
//| 圧縮状態の短縮テキスト（一覧表示用）                              |
//+------------------------------------------------------------------+
string CCOMP_StateShortText(const CCOMP_STATE st)
  {
   switch(st)
     {
      case CCOMP_TRANSITION:         return "発射";
      case CCOMP_TIGHT_COMPRESSION:  return "超圧";
      case CCOMP_STRONG_COMPRESSION: return "強圧";
      case CCOMP_COMPRESSION:        return "圧縮";
      default:                       return "";
     }
  }

//--- 表示幅（全角=2, 半角=1）と、列を揃えるためのパディングヘルパー
int TextDisplayWidth(const string s)
  {
   int w = 0;
   for(int k = 0; k < StringLen(s); k++)
      w += (StringGetCharacter(s, k) > 0x7F) ? 2 : 1;
   return w;
  }

string PadToDisplayWidth(const string s, const int width)
  {
   string r = s;
   int w = TextDisplayWidth(s);
   while(w < width) { r += " "; w++; }
   return r;
  }

//+------------------------------------------------------------------+
int ParseSymbols(string src, string &outArr[])
  {
   string raw[];
   int n = StringSplit(src, ',', raw);
   int count = 0;
   ArrayResize(outArr, n);
   for(int i = 0; i < n; i++)
     {
      string s = raw[i];
      StringTrimLeft(s); StringTrimRight(s);
      if(StringLen(s) == 0) continue;
      outArr[count] = s;
      count++;
     }
   ArrayResize(outArr, count);
   return count;
  }

//+------------------------------------------------------------------+
color CCOMP_StateColor(const CCOMP_STATE st)
  {
   switch(st)
     {
      case CCOMP_COMPRESSION:        return clrYellow;
      case CCOMP_STRONG_COMPRESSION: return clrOrange;
      case CCOMP_TIGHT_COMPRESSION:  return clrRed;
      case CCOMP_TRANSITION:         return clrAqua;
      default:                       return clrWhite;
     }
  }

//+------------------------------------------------------------------+
string TFName(const ENUM_TIMEFRAMES tf)
  {
   string s = EnumToString(tf);
   StringReplace(s, "PERIOD_", "");
   return s;
  }

void ComputeRowImminence(const int idx, REL_Result &rr, EVT_Info &ev)
  {
   EVT_GetInfo(g_scan[idx].symbol, PeriodSeconds(g_scan[idx].tf), ev);
   int si = idx / g_tfCount;
   int ti = idx % g_tfCount;
   REL_Compute(si, ti, g_immScore, g_immAct, g_immUp, g_scan[idx].score, ev.score, rr);
  }

string GVKey(const int i, const string field)
  {
   return "CCOMP_" + field + "_" + g_scan[i].symbol + "_" + IntegerToString(PeriodSeconds(g_scan[i].tf));
  }

string TransitionHoldGVKey(const int i)
  {
   return "CCOMP_Hold_" + g_scan[i].symbol + "_" + IntegerToString(PeriodSeconds(g_scan[i].tf));
  }

string OutcomeGVKey(const int i)
  {
   return "CCOMP_Outcome_" + g_scan[i].symbol + "_" + IntegerToString(PeriodSeconds(g_scan[i].tf));
  }

void SaveTransitionHoldState(const int i)
  {
   string key = TransitionHoldGVKey(i);
   if(g_transitionHoldRemaining[i] > 0)
      GlobalVariableSet(key, (double)g_transitionHoldRemaining[i]);
   else if(GlobalVariableCheck(key))
      GlobalVariableDel(key);
  }

int OutcomeCodeFromText(const string outcome)
  {
   if(outcome == "上方ブレイク") return 1;
   if(outcome == "下方ブレイク") return 2;
   if(outcome == "だまし候補") return 3;
   if(outcome == "不発") return 4;
   if(outcome == "方向感なし") return 5;
   if(outcome == "方向未確定") return 6;
   if(outcome == "判定保留") return 7;
   return 0;
  }

string OutcomeTextFromCode(const int code)
  {
   if(code == 1) return "上方ブレイク";
   if(code == 2) return "下方ブレイク";
   if(code == 3) return "だまし候補";
   if(code == 4) return "不発";
   if(code == 5) return "方向感なし";
   if(code == 6) return "方向未確定";
   if(code == 7) return "判定保留";
   return "";
  }

void SaveOutcomeState(const int i)
  {
   string key = OutcomeGVKey(i);
   if(StringLen(g_lastOutcome[i]) > 0)
     {
      GlobalVariableSet(key, (double)g_lastOutcomeTime[i]);
      GlobalVariableSet(key + "_CODE", (double)OutcomeCodeFromText(g_lastOutcome[i]));
     }
  }

void LoadLastOutcomes()
  {
   for(int i = 0; i < g_scanTotal; i++)
     {
      string key = OutcomeGVKey(i);
      if(GlobalVariableCheck(key) && GlobalVariableCheck(key + "_CODE"))
        {
         g_lastOutcomeTime[i] = (datetime)(long)GlobalVariableGet(key);
         g_lastOutcome[i] = OutcomeTextFromCode((int)GlobalVariableGet(key + "_CODE"));
        }
     }
  }

void LoadTransitionHoldStates()
  {
   for(int i = 0; i < g_scanTotal; i++)
     {
      string key = TransitionHoldGVKey(i);
      if(GlobalVariableCheck(key))
        {
         g_transitionHoldRemaining[i] = (int)GlobalVariableGet(key);
        }
     }
  }

CCOMP_STATE DisplayStateForRow(const int i)
  {
   if(g_scan[i].state == CCOMP_TRANSITION || g_transitionHoldRemaining[i] > 0)
      return CCOMP_TRANSITION;
   return g_scan[i].state;
  }

void SaveSpikeState(const int i)
  {
   GlobalVariableSet(GVKey(i, "SU"), (double)g_spikeUntil[i]);
   GlobalVariableSet(GVKey(i, "SD"), g_spikeUp[i] ? 1.0 : 0.0);
   GlobalVariableSet(GVKey(i, "SR"), g_spikeRatio[i]);
   GlobalVariableSet(GVKey(i, "SZ"), g_spikeZ[i]);
  }

void SaveSuppressed(const int i, const bool on)
  {
   string k = GVKey(i, "SP");
   if(on)
      GlobalVariableSet(k, 1.0);
   else if(GlobalVariableCheck(k))
      GlobalVariableDel(k);
  }

bool EpisodeFire(const int i, const string field, const datetime now)
  {
   string key = GVKey(i, field);
   bool active = (GlobalVariableCheck(key) && GlobalVariableGet(key) > (double)now);
   GlobalVariableSet(key, (double)(now + (datetime)(SpikeHoldBars * PeriodSeconds(g_scan[i].tf))));
   return !active;
  }

void LoadSpikeStates()
  {
   datetime now = TimeCurrent();
   for(int i = 0; i < g_scanTotal; i++)
     {
      string ku = GVKey(i, "SU");
      if(GlobalVariableCheck(ku))
        {
         datetime until = (datetime)(long)GlobalVariableGet(ku);
         if(until > now)
           {
            g_spikeUntil[i] = until;
            g_spikeUp[i]    = (GlobalVariableGet(GVKey(i, "SD")) > 0.5);
            g_spikeRatio[i] = GlobalVariableGet(GVKey(i, "SR"));
            g_spikeZ[i]     = GlobalVariableGet(GVKey(i, "SZ"));
           }
         else
           {
            GlobalVariableDel(ku);
            GlobalVariableDel(GVKey(i, "SD"));
            GlobalVariableDel(GVKey(i, "SR"));
            GlobalVariableDel(GVKey(i, "SZ"));
           }
        }
      if(GlobalVariableCheck(GVKey(i, "SP")))
         g_suppressed[i] = true;
     }
  }

//+------------------------------------------------------------------+
//| 累積結果統計 (CCV148_ キーを維持)                                  |
//+------------------------------------------------------------------+
string OutcomeStatKey(const int i, const int metric, const int scoreBucket=-1)
  {
   string base = g_scan[i].symbol + "_" + IntegerToString(PeriodSeconds(g_scan[i].tf));
   if(scoreBucket >= 0)
      return "CCV148_SC_" + base + "_" + IntegerToString(scoreBucket) + "_" + IntegerToString(metric);
   return "CCV148_ST_" + base + "_" + IntegerToString(metric);
  }

double OutcomeStatGet(const int i, const int metric, const int scoreBucket=-1)
  {
   string key = OutcomeStatKey(i, metric, scoreBucket);
   return (GlobalVariableCheck(key) ? GlobalVariableGet(key) : 0.0);
  }

void OutcomeStatIncrement(const int i, const int metric, const int scoreBucket=-1)
  {
   string key = OutcomeStatKey(i, metric, scoreBucket);
   GlobalVariableSet(key, OutcomeStatGet(i, metric, scoreBucket) + 1.0);
  }

void UpdateOutcomeStatistics(const int i, const int startScore, const string outcome)
  {
   int metric = 6;
   if(outcome == "上方ブレイク") metric = 1;
   else if(outcome == "下方ブレイク") metric = 2;
   else if(outcome == "だまし候補") metric = 3;
   else if(outcome == "不発") metric = 4;
   else if(outcome == "方向感なし") metric = 5;

   OutcomeStatIncrement(i, 0);
   OutcomeStatIncrement(i, metric);
   int bucket = MathMax(0, MathMin(8, startScore));
   OutcomeStatIncrement(i, 0, bucket);
   OutcomeStatIncrement(i, metric, bucket);
  }

double TransitionHistoricalQuality(const int i)
  {
   double total = OutcomeStatGet(i, 0);
   if(total <= 0.0) return 0.0;
   double up = OutcomeStatGet(i, 1);
   double down = OutcomeStatGet(i, 2);
   double falseCount = OutcomeStatGet(i, 3);
   double breakout = up + down;
   double breakoutRate = breakout / total;
   double directionBias = (breakout > 0.0 ? MathAbs(up - down) / breakout : 0.0);
   double falseRate = falseCount / total;
   double minSamples = (double)MathMax(1, InpRankingMinSamples);
   double reliability = total / (total + minSamples);
   double quality = (breakoutRate * 0.50 + directionBias * 0.20 - falseRate * 0.30);
   return quality * reliability;
  }

double TransitionRankingScore(const int i)
  {
   double liveScore = (double)g_scan[i].score;
   if(!InpEnableTransitionRanking) return liveScore * 10.0;
   return liveScore * 10.0 + TransitionHistoricalQuality(i) * MathMax(0.0, InpRankingHistoryWeight);
  }

// STEP 4-1：ランキングの、仮の重み
// ログが溜まるまでの、仮置き。あとで、CSVで直す
double TransitionRankingScore_STEP4(const int i)
  {
   double base = TransitionRankingScore(i);

   // ロンドン = 少しだけ上 / 時間外 = 少しだけ下
   string sess = JSTSessionCode();
   double sessBonus = 0.0;
   if(sess == "LONDON") sessBonus = 5.0;
   else if(sess == "OFF") sessBonus = -5.0;

   // H4強レンジ = 少しだけ上
   // 修正：ここで H4RangeUpdate を呼ばない。UpdateAndDraw の前半で、全通貨分もう計算済み
   // ソートのたびに呼び直すと、重くなるから、計算済みの g_h4RangeState を見るだけ
   double h4Bonus = 0.0;
   int si4 = i / g_tfCount;
   int h4State4b = (si4 >= 0 && si4 < g_symbolCount) ? g_h4RangeState[si4] : 0;
   if(h4State4b == 2) h4Bonus = 5.0;
   else if(h4State4b == 1) h4Bonus = 2.0;
   
   return base + sessBonus + h4Bonus;
  }
// STEP 4-4：STEP4の、内訳を、出す
// base = 今までのランキング / sess = 時間帯 / h4 = H4レンジ
// 解説パネルで、確認するためだけ。並び替え自体は、変えない
void TransitionRankingScore_STEP4_Detail(const int i, double &baseOut, double &sessOut, double &h4Out)
  {
   baseOut = TransitionRankingScore(i);

   string sess = JSTSessionCode();
   sessOut = 0.0;
   if(sess == "LONDON") sessOut = 5.0;
   else if(sess == "OFF") sessOut = -5.0;

   h4Out = 0.0;
   int si4 = i / g_tfCount;
   int h4State4 = (si4 >= 0 && si4 < g_symbolCount) ? g_h4RangeState [si4]: 0;
   if(h4State4 == 2) h4Out = 5.0;
   else if(h4State4 == 1) h4Out = 2.0;   
  } 
// clean-8：発射のあと、幅が戻ったか
// 戻り = 発射後の高安幅が、ATRの0.5倍以下
// 拡大 = それ以上。まだ12本待たなくても、その場で分かる
string PostLaunchWidthText(const int i)
  {
   if(!g_verification[i].active) return "";
   if(g_verification[i].startATR <= 0.0) return "";
   double w = (g_verification[i].maxHigh - g_verification[i].minLow) / g_verification[i].startATR;
   if(w <= 0.50) return " [幅戻り]";
   return " [幅拡大]";
  }  
string TransitionRankingBrief(const int i)
  {
   double total = OutcomeStatGet(i, 0);
   double up = OutcomeStatGet(i, 1);
   double down = OutcomeStatGet(i, 2);
   double falseCount = OutcomeStatGet(i, 3);
   double noMove = OutcomeStatGet(i, 4);
   double noDir = OutcomeStatGet(i, 5);
   double breakout = up + down;
   double bias = (breakout > 0.0 ? MathAbs(up - down) / breakout * 100.0 : 0.0);
   double falseRate = (total > 0.0 ? falseCount / total * 100.0 : 0.0);
   string direction = (up > down ? "上優勢" : (down > up ? "下優勢" : "方向均衡"));
   return StringFormat("過去%.0f件 %s 偏り%.0f%% だまし%.0f%% [上%.0f/下%.0f/だまし%.0f/不発%.0f/方向なし%.0f]",
                       total, direction, bias, falseRate, up, down, falseCount, noMove, noDir);
  }

string TransitionRankingBriefShort(const int i)
  {
   double total = OutcomeStatGet(i, 0);
   double up = OutcomeStatGet(i, 1);
   double down = OutcomeStatGet(i, 2);
   double falseCount = OutcomeStatGet(i, 3);
   double falseRate = (total > 0.0 ? falseCount / total * 100.0 : 0.0);
   return StringFormat("過%.0f 上%.0f下%.0f だま%.0f%%", total, up, down, falseRate);
  }

bool PassFilter(const int kind, const CCOMP_STATE dispState)
  {
   // すっきり = 急変 / 圧縮 / 強圧 / 超圧 / 発射
   // ウォルフ / ハーモニックは、通さない
   if(g_filterMode == 6)
     {
      if(kind == 1) return true;
      if(kind == 0 && (dispState == CCOMP_COMPRESSION || dispState == CCOMP_STRONG_COMPRESSION || dispState == CCOMP_TIGHT_COMPRESSION || dispState == CCOMP_TRANSITION))
         return true;
      return false;
     }
   if(g_filterMode == 0) return true;
   if(g_filterMode == 1) return (kind == 0 && dispState == CCOMP_TRANSITION);
   if(g_filterMode == 2) return (kind == 1);
   if(g_filterMode == 3) return (kind == 0 && dispState == CCOMP_TIGHT_COMPRESSION);
   if(g_filterMode == 4) return (kind == 0 && dispState == CCOMP_STRONG_COMPRESSION);
   if(g_filterMode == 5) return (kind == 0 && dispState == CCOMP_COMPRESSION);
   return true;
  }

// 同じ通貨ペアで、圧縮している時間足が何個あるか数える
// 例：AUDUSD M30が圧縮で、AUDUSD M5も圧縮なら、2個
int CascadeCount(const string sym)
  {
   int cnt = 0;
   for(int k = 0; k < g_scanTotal; k++)
     {
      if(g_scan[k].symbol != sym) continue;
      if(!g_scan[k].ready) continue;
      CCOMP_STATE st = DisplayStateForRow(k);
      if(st == CCOMP_COMPRESSION || st == CCOMP_STRONG_COMPRESSION || st == CCOMP_TIGHT_COMPRESSION || st == CCOMP_TRANSITION)
         cnt++;
     }
   return cnt;
  }

// H4 200EMAフィルター A1 + 幅
// 1=買いのみ / -1=売りのみ / 0=なし
// 一度、買いのみになったら、反対側まで行かないと、変わらない。チカチカ防止
int H4FilterUpdate(const int si)
  {
   if(!InpH4EMA_DirectionFilter) return 0;
   if(si < 0 || si >= g_symbolCount) return 0;

   // EMA ONのときは、今まで通り
   if(InpEMAAlignEnable)
     {
      if(!g_emaAlign[si].ready) return g_h4FilterState[si];
      EMA_ALIGN_Result ea = g_emaAlign[si];
      double band = ea.atrH4 * InpH4EMA_FilterBandATR;
      if(band < 0) band = 0;
      int cur = g_h4FilterState[si];
      if(cur != 1 && ea.distH4 > band && ea.slopeH4 > 0) cur = 1;
      else if(cur != -1 && ea.distH4 < -band && ea.slopeH4 < 0) cur = -1;
      g_h4FilterState[si] = cur;
      return cur;
     }

   // EMA OFFのときは、ここだけ、別で、計算する
   // 今のチャートの通貨だけ、見る。他の通貨は、前のまま
   if(g_symbols[si] != _Symbol) return g_h4FilterState[si];
   if(g_h4EMAHandle == INVALID_HANDLE) return g_h4FilterState[si];

   double emaNowBuf[1];
   double emaPrevBuf[1];
   if(CopyBuffer(g_h4EMAHandle, 0, 0, 1, emaNowBuf) != 1) return g_h4FilterState[si];
   if(CopyBuffer(g_h4EMAHandle, 0, 10, 1, emaPrevBuf) != 1) return g_h4FilterState[si];

   double emaNow = emaNowBuf[0];
   double emaPrev = emaPrevBuf[0];
   double slope = emaNow - emaPrev; // 傾き = 値の差
   double price = SymbolInfoDouble(_Symbol, SYMBOL_BID);
   double dist = price - emaNow; // 価格 - 200EMA

   // ATRが、無いときは、幅を、0に、する。EMAが、基準になる
   double band = 0.0;
   int cur2 = g_h4FilterState[si];
   if(cur2 != 1 && dist > band && slope > 0) cur2 = 1;
   else if(cur2 != -1 && dist < -band && slope < 0) cur2 = -1;

   g_h4FilterState[si] = cur2;
   return cur2;
  }

// A-3：H4レンジ判定
// 2 = 強いレンジ / 1 = レンジ注意 / 0 = トレンド
// slopeNorm = 傾きの大きさ ÷ H4 ATR
// distNorm  = 距離の大きさ ÷ H4 ATR
int H4RangeJudge(const double slopeNorm, const double distNorm)
  {
   // 強いレンジ：傾きも、距離も、両方、小さい
   if(slopeNorm <= InpH4Range_SlopeStrong && distNorm <= InpH4Range_DistStrong)
      return 2;

   // レンジ注意：傾きか、距離の、どちらかが、小さい
   if(slopeNorm <= InpH4Range_SlopeWarn || distNorm <= InpH4Range_DistWarn)
      return 1;

   // それ以外は、トレンド
   return 0;
  }

// A-3：H4レンジを、計算する
// EMA ON = g_emaAlign を、使い回す。EMA OFF = 今のチャートだけ、別で、計算する
int H4RangeUpdate(const int si)
  {
   if(si < 0 || si >= g_symbolCount) return 0;

   double slopeNorm = 0.0;
   double distNorm = 0.0;

   // EMA ONのとき
   if(InpEMAAlignEnable)
     {
      if(!g_emaAlign[si].ready) return g_h4RangeState[si];
      EMA_ALIGN_Result ea = g_emaAlign[si];
      if(ea.atrH4 <= 0.0) return g_h4RangeState[si];
      slopeNorm = MathAbs(ea.slopeH4Val) / ea.atrH4; // A-3：向き（-1/0/1）ではなく、大きさを使う
      distNorm = MathAbs(ea.distH4) / ea.atrH4;
      g_h4RangeDir[si] = (ea.slopeH4Val > 0.0 ? 1 : (ea.slopeH4Val < 0.0 ? -1 : 0));
     }
   else
     {
      // EMA OFFのときは、今のチャートの通貨だけ、見る
      if(g_symbols[si] != _Symbol) return g_h4RangeState[si];
      if(g_h4EMAHandle == INVALID_HANDLE) return g_h4RangeState[si];
      if(g_h4ATRHandle == INVALID_HANDLE) return g_h4RangeState[si];

      double emaNowBuf[1];
      double emaPrevBuf[1];
      double atrBuf[1];
      if(CopyBuffer(g_h4EMAHandle, 0, 0, 1, emaNowBuf) != 1) return g_h4RangeState[si];
      if(CopyBuffer(g_h4EMAHandle, 0, 10, 1, emaPrevBuf) != 1) return g_h4RangeState[si];
      if(CopyBuffer(g_h4ATRHandle, 0, 1, 1, atrBuf) != 1) return g_h4RangeState[si];
      if(atrBuf[0] <= 0.0) return g_h4RangeState[si];

      double emaNow = emaNowBuf[0];
      double emaPrev = emaPrevBuf[0];
      double price = SymbolInfoDouble(_Symbol, SYMBOL_BID);
      slopeNorm = MathAbs(emaNow - emaPrev) / atrBuf[0];
      distNorm = MathAbs(price - emaNow) / atrBuf[0];
      g_h4RangeDir[si] = (emaNow > emaPrev ? 1 : (emaNow < emaPrev ? -1 : 0));
     }

   g_h4RangeSlopeNorm[si] = slopeNorm;
   g_h4RangeDistNorm[si] = distNorm;
   g_h4RangeState[si] = H4RangeJudge(slopeNorm, distNorm);
   return g_h4RangeState[si];
  }
// STEP 3-1：ログ用の、時間帯の、短いコード
// TOKYO / LONDON / NY / OFF の、4つだけ
string JSTSessionCode()
  {
   datetime jst = TimeGMT() + (datetime)(9 * 3600);
   MqlDateTime dt;
   TimeToStruct(jst, dt);
   int h = dt.hour;
   if(h >= 9 && h < 15) return "TOKYO";
   if(h >= 16 && h < 21) return "LONDON";
   if(h >= 22 || h < 3) return "NY";
   return "OFF";
  }
// STEP 1-1：今の時間帯を、日本時間で、返す
// サーバー時間と、ズレないように、TimeGMT + 9時間で、統一する
string JSTSessionText()
  {
   datetime jst = TimeGMT() + (datetime)(9 * 3600);
   MqlDateTime dt;
   TimeToStruct(jst, dt);
   int h = dt.hour;

   // 東京 9:00〜15:00
   if(h >= 9 && h < 15)
      return "東京時間です。レンジが多く、発射しても戻りやすいです";
   // ロンドン 16:00〜21:00
   if(h >= 16 && h < 21)
      return "ロンドン時間です。動き出すことが多く、東京のレンジを抜けやすいです";
   // ニューヨーク 22:00〜翌3:00
   if(h >= 22 || h < 3)
      return "ニューヨーク時間です。伸びるか、だましになるか、どっちかです";
   // それ以外：深夜〜早朝、東京開始前
   return "時間外です。動かないことが多く、様子見です";
  }  
string FilterModeText()
  {
   if(g_filterMode == 1) return "表示: 発射のみ";
   if(g_filterMode == 2) return "表示: 急変のみ";
   if(g_filterMode == 3) return "表示: 超圧のみ";
   if(g_filterMode == 4) return "表示: 強圧のみ";
   if(g_filterMode == 5) return "表示: 圧縮のみ";
   if(g_filterMode == 6) return "表示: すっきり";
   return "表示: 全部";
  }

void VerificationUpdateTransition(const int i)
  {
   if(!InpEnableOutcomeJudge || !g_verification[i].active) return;

   double high = iHigh(g_scan[i].symbol, g_scan[i].tf, 1);
   double low  = iLow(g_scan[i].symbol, g_scan[i].tf, 1);
   double cls  = iClose(g_scan[i].symbol, g_scan[i].tf, 1);

   if(high > g_verification[i].maxHigh) g_verification[i].maxHigh = high;
   if(low  < g_verification[i].minLow)  g_verification[i].minLow  = low;

   int startShift = iBarShift(g_scan[i].symbol, g_scan[i].tf, g_verification[i].startTime, true);
   if(startShift < 1)
     {
      g_verification[i].active = false;
      return;
     }
   g_verification[i].barsElapsed = MathMax(0, startShift - 1);

   double atr = g_verification[i].startATR;
   if(atr <= 0.0)
     {
      double atrBuf[1];
      if(CopyBuffer(g_scan[i].atrHandle, 0, 1, 1, atrBuf) == 1)
         atr = atrBuf[0];
     }

   double upTarget   = g_verification[i].startPrice + atr * InpOutcomeATRMultiplier;
   double downTarget = g_verification[i].startPrice - atr * InpOutcomeATRMultiplier;

   if(g_verification[i].hitDir == 0)
     {
      if(g_verification[i].maxHigh >= upTarget)
         g_verification[i].hitDir = 1;
      else if(g_verification[i].minLow <= downTarget)
         g_verification[i].hitDir = -1;
     }
   else if(!g_verification[i].reverted)
     {
      if((g_verification[i].hitDir > 0 && cls <= g_verification[i].startPrice) ||
         (g_verification[i].hitDir < 0 && cls >= g_verification[i].startPrice))
         g_verification[i].reverted = true;
     }

   if(g_verification[i].barsElapsed >= MathMax(1, InpTransitionMeasureBars))
      JudgeAndFinishTransition(i);
  }

void JudgeAndFinishTransition(const int i)
  {
   CCOMP_VerificationEvent e = g_verification[i];
   if(e.startATR <= 0.0)
     {
      g_lastOutcome[i] = "判定保留";
      g_lastOutcomeTime[i] = TimeCurrent();
      g_verification[i].active = false;
      SaveOutcomeState(i);
      return;
     }

   double threshold = e.startATR * MathMax(0.05, InpOutcomeATRMultiplier);
   double upExcursion = MathMax(0.0, e.maxHigh - e.startPrice);
   double downExcursion = MathMax(0.0, e.startPrice - e.minLow);
   double net = iClose(g_scan[i].symbol, g_scan[i].tf, 1) - e.startPrice;
   double returnBand = threshold * 0.25;
   double falseExcursion = e.startATR * 0.75;

   bool hitUp   = (e.maxHigh >= e.startPrice + threshold);
   bool hitDown = (e.minLow  <= e.startPrice - threshold);

   string outcome = "不発";
   if(hitUp && hitDown)
      outcome = "方向感なし";
   else if(e.reverted)
      outcome = "だまし候補";
   else if(MathAbs(net) <= returnBand && MathMax(upExcursion, downExcursion) >= falseExcursion)
      outcome = "だまし候補";
   else if(hitUp)
      outcome = "上方ブレイク";
   else if(hitDown)
      outcome = "下方ブレイク";

   // STEP 3-2：発射のあとの、幅と、戻りを、ログに残す
   // ここは、12本追い終わったときだけ、1回だけ、通る
   if(SLG_IsOn() && e.startATR > 0.0)
     {
      // 発射してからの、一番広い幅 ÷ ATR
      double widthAfter = (e.maxHigh - e.minLow) / e.startATR;
      // 終わったときの、直近1本の幅 ÷ ATR
      double curHigh = iHigh(g_scan[i].symbol, g_scan[i].tf, 1);
      double curLow  = iLow(g_scan[i].symbol, g_scan[i].tf, 1);
      double widthNow = 0.0;
      if(curHigh > 0.0 && curLow > 0.0)
         widthNow = (curHigh - curLow) / e.startATR;
      // 戻ったかどうか：1 = 戻った / 0 = 戻ってない
      int reversal = (e.reverted ? 1 : 0);

      string feat2 = StringFormat("outcome=%s;width_after=%.2f;width_now=%.2f;reversal=%d;start_score=%d",
                                  outcome, widthAfter, widthNow, reversal, e.startScore);
      double pxNow = iClose(g_scan[i].symbol, g_scan[i].tf, 1);
      if(pxNow > 0.0)
         SLG_LogEvent("TRANSITION_END", g_scan[i].symbol, g_scan[i].tf, TimeCurrent(), pxNow, e.startATR, feat2);
     }
   g_lastOutcome[i]     = outcome;
   g_lastOutcomeTime[i] = TimeCurrent();
   UpdateOutcomeStatistics(i, e.startScore, outcome);
   g_verification[i].active = false;
   SaveOutcomeState(i);
  }

int OnInit()
  {
   ObjectsDeleteAll(0, "CCOMP_Scan_");
   ObjectsDeleteAll(0, "CCOMP_Wick_");
   ObjectsDeleteAll(0, "CCOMP_WickHL_");   
   g_symbolCount = ParseSymbols(InpSymbols, g_symbols);

   ENUM_TIMEFRAMES tmp[];
   ArrayResize(tmp, 7);
   int c = 0;
   if(ScanD1)  tmp[c++] = PERIOD_D1;
   if(ScanH4)  tmp[c++] = PERIOD_H4;
   if(ScanH1)  tmp[c++] = PERIOD_H1;
   if(ScanM30) tmp[c++] = PERIOD_M30;
   if(ScanM15) tmp[c++] = PERIOD_M15;
   if(ScanM5)  tmp[c++] = PERIOD_M5;
   if(ScanM1)  tmp[c++] = PERIOD_M1;
   g_tfCount = c;
   ArrayResize(g_tfList, c);
   for(int i = 0; i < c; i++) g_tfList[i] = tmp[i];

   ArrayResize(g_wickTfList, 7);
   int wc = 0;
   if(ScanD1)  g_wickTfList[wc++] = PERIOD_D1;
   if(ScanH4)  g_wickTfList[wc++] = PERIOD_H4;
   if(ScanH1)  g_wickTfList[wc++] = PERIOD_H1;
   if(ScanM30) g_wickTfList[wc++] = PERIOD_M30;
   if(ScanM15) g_wickTfList[wc++] = PERIOD_M15;
   if(ScanM5)  g_wickTfList[wc++] = PERIOD_M5;
   if(WickScanM1) g_wickTfList[wc++] = PERIOD_M1;
   g_wickTfCount = wc;
   ArrayResize(g_wickTfList, wc);
   ArrayResize(g_wickHistory, WickMaxHistory);

   if(g_symbolCount == 0 || g_tfCount == 0)
     {
      Print("CCompression_Scanner: 監視対象の通貨ペアまたは時間足が0件です");
      return(INIT_FAILED);
     }

   g_scanTotal = g_symbolCount * g_tfCount;
   ArrayResize(g_scan, g_scanTotal);
   
   ArrayResize(g_lastRowText, MaxRows);
   ArrayResize(g_lastRowColor, MaxRows);
   ArrayResize(g_spikeUntil, g_scanTotal);
   ArrayResize(g_spikeUp,    g_scanTotal);
   ArrayResize(g_spikeRatio, g_scanTotal);
   ArrayResize(g_spikeZ,     g_scanTotal);
   ArrayResize(g_suppressed, g_scanTotal);
   ArrayResize(g_td,    g_scanTotal);
   ArrayResize(g_tdBar, g_scanTotal);
   ArrayResize(g_wlf,    g_scanTotal);
   ArrayResize(g_wlfBar, g_scanTotal);
   ArrayResize(g_ich,    g_scanTotal);
   ArrayResize(g_ichBar, g_scanTotal);
   ArrayResize(g_harm,   g_scanTotal);
   ArrayResize(g_harmBar, g_scanTotal);
   ArrayResize(g_vol,    g_scanTotal); // 出来高配列の初期化
   ArrayResize(g_ttm,    g_scanTotal); // TTM Squeeze配列の初期化 (追加)
   ArrayResize(g_rsi,    g_scanTotal); // RSIダイバージェンス配列の初期化（追加）
   ArrayResize(g_st,     g_scanTotal); // Supertrend配列の初期化（追加）
   ArrayResize(g_don,    g_scanTotal); // Donchian配列の初期化（追加）
   ArrayResize(g_LastAIInputs, g_scanTotal);  // AI入力配列の初期化（追加）
   ArrayResize(g_LastAIPreds,  g_scanTotal);  // AI予測配列の初期化（追加）
   ArrayResize(g_baseBar, g_scanTotal);

   ArrayResize(g_transitionHoldRemaining, g_scanTotal);
   ArrayResize(g_returnComp, g_scanTotal);
   ArrayResize(g_returnCompBars, g_scanTotal);
   ArrayResize(g_hasUpdatedSinceInit, g_scanTotal);
   ArrayResize(g_lastTransitionLogBar, g_scanTotal);
   ArrayResize(g_verification, g_scanTotal);
   ArrayResize(g_lastOutcome, g_scanTotal);
   ArrayResize(g_lastOutcomeTime, g_scanTotal);
   ArrayResize(g_emaAlign, g_symbolCount); // symbol分だけ
   ArrayResize(g_pivot, g_symbolCount); // BB/Pivot：通貨分だけ
   for(int siP = 0; siP < g_symbolCount; siP++)
      ZeroMemory(g_pivot[siP]);
   ArrayResize(g_h4FilterState, g_symbolCount);
   ArrayResize(g_h4RangeState, g_symbolCount);
   ArrayResize(g_h4RangeSlopeNorm, g_symbolCount);
   ArrayResize(g_h4RangeDistNorm, g_symbolCount);
   ArrayResize(g_h4RangeDir, g_symbolCount);
   for(int siR = 0; siR < g_symbolCount; siR++)
     {
      g_h4RangeState[siR] = 0;
      g_h4RangeSlopeNorm[siR] = 0.0;
      g_h4RangeDistNorm[siR] = 0.0;
      g_h4RangeDir[siR] = 0;
     }
   for(int si0b = 0; si0b < g_symbolCount; si0b++)
      g_h4FilterState[si0b] = 0;
   for(int si0 = 0; si0 < g_symbolCount; si0++)
     {
      ZeroMemory(g_emaAlign[si0]); // ← ゴミを消す。ready=false, eqs=0 になる
      // 3. 前の数字があれば、すぐ、出す。無ければ、ダッシュのまま
      EMA_AlignLoadGV(g_symbols[si0], g_emaAlign[si0]);
     }
   
   for(int tk = 0; tk < g_scanTotal; tk++)
     {
      g_tdBar[tk]      = 0;
      g_td[tk].ready   = false;
      g_td[tk].recent  = false;
      g_wlfBar[tk]     = 0;
      g_wlf[tk].ready  = false;
      g_wlf[tk].found  = false;
      g_ichBar[tk]     = 0;
      g_ich[tk].ready  = false;
      g_baseBar[tk]    = 0;
      g_harmBar[tk]    = 0;
      g_harm[tk].ready = false;
      g_harm[tk].found = false;
      g_rsi[tk].ready  = false;  // RSI初期化（追加）
      g_rsi[tk].divDir = 0;
      g_rsi[tk].rsiNow = 50.0;
      g_st[tk].ready   = false;  // Supertrend初期化（追加）
      g_st[tk].dir     = 0;
      g_don[tk].ready  = false;  // Donchian初期化（追加）
      g_don[tk].dir    = 0;
      g_don[tk].pos    = 0;
      g_transitionHoldRemaining[tk] = 0;
      g_returnComp[tk] = false;
      g_returnCompBars[tk] = 0;
      g_hasUpdatedSinceInit[tk]     = false;
      g_lastTransitionLogBar[tk]    = 0;
      g_verification[tk].active     = false;
      g_lastOutcome[tk]             = "";
      g_lastOutcomeTime[tk]         = 0;
      g_spikeUntil[tk]              = 0;
      g_spikeUp[tk]                 = false;
      g_spikeRatio[tk]              = 0.0;
      g_spikeZ[tk]                  = 0.0;
      g_suppressed[tk]              = false;
     }

   for(int si = 0; si < g_symbolCount; si++)
      for(int ti = 0; ti < g_tfCount; ti++)
        {
         int idx = si * g_tfCount + ti;
         if(!CCOMP_InitInstance(g_scan[idx], g_symbols[si], g_tfList[ti]))
            PrintFormat("初期化失敗: %s %s", g_symbols[si], EnumToString(g_tfList[ti]));
        }
   // フィルター用：今のチャートの、H4 200EMAだけ、作る
   g_h4EMAHandle = iMA(_Symbol, PERIOD_H4, 200, 0, MODE_EMA, PRICE_CLOSE);
   g_h4ATRHandle = iATR(_Symbol, PERIOD_H4, 14);
   g_h4EMA_Prev = 0.0;
   g_strength.InitCurrencies(); // 30.14 STEP 2-2：通貨一覧を作る
   ArrayResize(g_h1EMAHandles, g_symbolCount);
   ArrayResize(g_h1ATRHandles, g_symbolCount);
   for(int siH = 0; siH < g_symbolCount; siH++)
     {
      if(StringLen(g_symbols[siH]) == 6)
        {
         g_h1EMAHandles[siH] = iMA(g_symbols[siH], PERIOD_H1, 200, 0, MODE_EMA, PRICE_CLOSE);
         g_h1ATRHandles[siH] = iATR(g_symbols[siH], PERIOD_H1, 14);
        }
      else
        {
         g_h1EMAHandles[siH] = INVALID_HANDLE;
         g_h1ATRHandles[siH] = INVALID_HANDLE;
        }
     }
   REL_Init(g_symbols, g_symbolCount, g_tfList, g_tfCount);

   SLG_Init();
   g_logOn   = GlobalVariableCheck("CCOMP_UI_LOG")   ? (GlobalVariableGet("CCOMP_UI_LOG")   > 0.5) : SLG_Enable;
   g_statsOn = GlobalVariableCheck("CCOMP_UI_STATS") ? (GlobalVariableGet("CCOMP_UI_STATS") > 0.5) : ShowStatsPanel;
   g_wickHL_On = GlobalVariableCheck("CCOMP_UI_WICKHL") ? (GlobalVariableGet("CCOMP_UI_WICKHL") > 0.5) : true;
   g_filterMode = GlobalVariableCheck("CCOMP_UI_FILTER") ? (int)GlobalVariableGet("CCOMP_UI_FILTER") : 0;
   g_bbOn = GlobalVariableCheck("CCOMP_UI_BB") ? (GlobalVariableGet("CCOMP_UI_BB") > 0.5) : true;
   g_pivotOn = GlobalVariableCheck("CCOMP_UI_PIVOT") ? (GlobalVariableGet("CCOMP_UI_PIVOT") > 0.5) : true;
   if(GlobalVariableCheck("CCOMP_UI_BTNPANELX"))
      g_btnPanelX = (int)GlobalVariableGet("CCOMP_UI_BTNPANELX");
   if(GlobalVariableCheck("CCOMP_UI_BTNPANELY"))
      g_btnPanelY = (int)GlobalVariableGet("CCOMP_UI_BTNPANELY");

   if(GlobalVariableCheck("CCOMP_UI_HARMDRAW"))
      g_harmDrawMode = (HARM_DRAW_MODE)(int)GlobalVariableGet("CCOMP_UI_HARMDRAW");
   else
      g_harmDrawMode = HARM_DRAW_FULL;
   SLG_SetOn(g_logOn);
   LoadSpikeStates();
   LoadTransitionHoldStates();
   LoadLastOutcomes();

   // CCV148_ キーを維持
   for(int mi = 0; mi < g_scanTotal; mi++)
     {
      if(OutcomeStatGet(mi, 0) > 0.0) continue;
      string baseOld = g_scan[mi].symbol + "_" + IntegerToString(PeriodSeconds(g_scan[mi].tf));
      string prefixes[3];
      prefixes[0] = "CCV147_";
      prefixes[1] = "CCV146_";
      prefixes[2] = "CCV130_";
      for(int pi = 0; pi < 3; pi++)
        {
         bool anyMoved = false;
         for(int m = 0; m <= 6; m++)
           {
            string kOld = prefixes[pi] + "ST_" + baseOld + "_" + IntegerToString(m);
            if(GlobalVariableCheck(kOld) && GlobalVariableGet(kOld) > 0.0)
              {
               GlobalVariableSet(OutcomeStatKey(mi, m), GlobalVariableGet(kOld));
               anyMoved = true;
              }
            for(int sc = 0; sc <= 8; sc++)
              {
               string kOldS = prefixes[pi] + "SC_" + baseOld + "_" + IntegerToString(sc) + "_" + IntegerToString(m);
               if(GlobalVariableCheck(kOldS) && GlobalVariableGet(kOldS) > 0.0)
                 {
                  GlobalVariableSet(OutcomeStatKey(mi, m, sc), GlobalVariableGet(kOldS));
                  anyMoved = true;
                 }
              }
           }
         if(anyMoved) break;
        }
     }

   if(UseWickDetector && WickLookbackBars > 0)
     {
      int tempCount = 0;
      int maxTemp = WickLookbackBars * g_symbolCount * g_wickTfCount;
      WICK_HistoryItem tempHistory[];
      ArrayResize(tempHistory, maxTemp);

      for(int shift = WickLookbackBars; shift >= 2; shift--)
        {
         for(int si = 0; si < g_symbolCount; si++)
           {
            for(int ti = 0; ti < g_wickTfCount; ti++)
              {
               string sym = g_symbols[si];
               ENUM_TIMEFRAMES tf = g_wickTfList[ti];

               WICK_Info wick;
               if(!WICK_Check(sym, tf, shift, WickRangeMult, WickMinRatio, wick)) continue;

               datetime barTime = iTime(sym, tf, shift);

               tempHistory[tempCount].symbol    = sym;
               tempHistory[tempCount].tf        = tf;
               tempHistory[tempCount].barTime   = barTime;
               tempHistory[tempCount].isUpper   = wick.isUpper;
               tempHistory[tempCount].wickRatio = wick.wickRatio;
               tempHistory[tempCount].multiplier = wick.multiplier;
               tempCount++;
              }
           }
        }

      g_wickHistoryCount = 0;
      ArrayResize(g_wickHistory, WickMaxHistory);

      for(int i = tempCount - 1; i >= 0 && g_wickHistoryCount < WickMaxHistory; i--)
        {
         g_wickHistory[g_wickHistoryCount] = tempHistory[i];
         g_wickHistoryCount++;
        }
     }

   EventSetTimer(MathMax(1, RefreshSeconds));
   AI_Init();
   return(INIT_SUCCEEDED);
  }

void OnDeinit(const int reason)
  {
   if(g_h4EMAHandle != INVALID_HANDLE)
     {
      IndicatorRelease(g_h4EMAHandle);
      g_h4EMAHandle = INVALID_HANDLE;
     }
     if(g_h4ATRHandle != INVALID_HANDLE)
     {
      IndicatorRelease(g_h4ATRHandle);
      g_h4ATRHandle = INVALID_HANDLE;
     }
   EventKillTimer();
   for(int i = 0; i < g_scanTotal; i++)
      CCOMP_ReleaseInstance(g_scan[i]);
   for(int siHR = 0; siHR < ArraySize(g_h1EMAHandles); siHR++)
      if(g_h1EMAHandles[siHR] != INVALID_HANDLE) IndicatorRelease(g_h1EMAHandles[siHR]); 
   for(int siHR = 0; siHR < ArraySize(g_h1ATRHandles); siHR++)
      if(g_h1ATRHandles[siHR] != INVALID_HANDLE) IndicatorRelease(g_h1ATRHandles[siHR]);
   EMA_AlignRelease();
   ObjectsDeleteAll(0, "CCOMP_Scan_");
   ObjectsDeleteAll(0, "CCOMP_Wick_");
   ObjectsDeleteAll(0, "CCOMP_WickHL_");
   WLF_ClearDrawing();
   HARM_ClearDrawing();
   AI_Deinit();
   EXIT_Clear();
   ChartRedraw(0);
  }

bool ShouldDisplay(const CCOMP_STATE st)
  {
   if(st == CCOMP_NORMAL) return false;
   if(st == CCOMP_TRANSITION) return ShowTransition;
   if(ShowOnlyStrongOrAbove)
      return (st == CCOMP_STRONG_COMPRESSION || st == CCOMP_TIGHT_COMPRESSION);
   return ShowCompression;
  }

string g_lastRowText[];
color  g_lastRowColor[];

void DrawRow(const int r, const string text, const color clr)
  {
   string name = "CCOMP_Scan_Row_" + IntegerToString(r);
   if(ObjectFind(0, name) < 0)
     {
      ObjectCreate(0, name, OBJ_LABEL, 0, 0, 0);
      ObjectSetInteger(0, name, OBJPROP_FONTSIZE, 9);
      ObjectSetString(0, name, OBJPROP_FONT, "MS Gothic");
      ObjectSetInteger(0, name, OBJPROP_SELECTABLE, true);
      ObjectSetInteger(0, name, OBJPROP_HIDDEN, true);
      ObjectSetInteger(0, name, OBJPROP_BACK, false);
      ObjectSetInteger(0, name, OBJPROP_CORNER, CORNER_LEFT_UPPER);
      ObjectSetInteger(0, name, OBJPROP_ANCHOR, ANCHOR_LEFT_UPPER);
     
     if(ArraySize(g_lastRowText) <= r)
        {
         ArrayResize(g_lastRowText, r + 1);
         ArrayResize(g_lastRowColor, r + 1);
        }
      g_lastRowText[r] = "";
      g_lastRowColor[r] = clrNONE;
     }

   // 同じ文字なら書き換えない。チカチカの原因はここ
   if(ArraySize(g_lastRowText) <= r)
     {
      ArrayResize(g_lastRowText, r + 1);
      ArrayResize(g_lastRowColor, r + 1);
      g_lastRowText[r] = "";
     }
   if(g_lastRowText[r] == text && g_lastRowColor[r] == clr)
      return; // 変わってないなら何もしない

   g_lastRowText[r] = text;
   g_lastRowColor[r] = clr;

   ObjectSetInteger(0, name, OBJPROP_XDISTANCE, PanelX);
   ObjectSetInteger(0, name, OBJPROP_YDISTANCE, PanelY + 32 + r * 16);
   ObjectSetString(0, name, OBJPROP_TEXT, text);
   ObjectSetInteger(0, name, OBJPROP_COLOR, clr);
  }
     
void DrawBBLines()
{
   if(!g_bbOn)
     {
      ObjectsDeleteAll(0, "CCOMP_BB_");
      return;
     }

   // ハンドルは使い回す。毎回 iMA を作ると重くて固まる
   static int h200 = INVALID_HANDLE;
   static int h20  = INVALID_HANDLE;
   if(h200 == INVALID_HANDLE)
      h200 = iMA(_Symbol, PERIOD_CURRENT, 200, 0, MODE_SMA, PRICE_CLOSE);
   if(h20 == INVALID_HANDLE)
      h20 = iMA(_Symbol, PERIOD_CURRENT, 20, 0, MODE_SMA, PRICE_CLOSE);

   // BB200：中心線だけ
   if(InpBB_Show200 && h200 != INVALID_HANDLE)
     {
      double buf[1];
      if(CopyBuffer(h200, 0, 0, 1, buf) == 1 && buf[0] > 0.0)
        {
         string obj = "CCOMP_BB_200";
         if(ObjectFind(0, obj) < 0)
            ObjectCreate(0, obj, OBJ_HLINE, 0, 0, buf[0]);
         ObjectSetDouble(0, obj, OBJPROP_PRICE, buf[0]);
         ObjectSetInteger(0, obj, OBJPROP_COLOR, clrDodgerBlue);
         ObjectSetInteger(0, obj, OBJPROP_STYLE, STYLE_DOT);
         ObjectSetInteger(0, obj, OBJPROP_WIDTH, 1);
         ObjectSetInteger(0, obj, OBJPROP_BACK, true);
         ObjectSetInteger(0, obj, OBJPROP_SELECTABLE, false);
         ObjectSetInteger(0, obj, OBJPROP_HIDDEN, true);
        }
     }
   else
      ObjectDelete(0, "CCOMP_BB_200");
   // BB20：中心線だけ
   if(InpBB_Show20 && h20 != INVALID_HANDLE)
     {
      double buf[1];
      if(CopyBuffer(h20, 0, 0, 1, buf) == 1 && buf[0] > 0.0)
        {
         string obj = "CCOMP_BB_20";
         if(ObjectFind(0, obj) < 0)
            ObjectCreate(0, obj, OBJ_HLINE, 0, 0, buf[0]);
         ObjectSetDouble(0, obj, OBJPROP_PRICE, buf[0]);
         ObjectSetInteger(0, obj, OBJPROP_COLOR, clrOrange);
         ObjectSetInteger(0, obj, OBJPROP_STYLE, STYLE_DOT);
         ObjectSetInteger(0, obj, OBJPROP_WIDTH, 1);
         ObjectSetInteger(0, obj, OBJPROP_BACK, true);
         ObjectSetInteger(0, obj, OBJPROP_SELECTABLE, false);
         ObjectSetInteger(0, obj, OBJPROP_HIDDEN, true);
        }
     }
   else
      ObjectDelete(0, "CCOMP_BB_20");
}

// BB/Pivot-1 修正：g_pivot のフィールド名を使わない
// 前日足の高値・安値・終値から、その場で Pivot を計算する
// BB/Pivot-2：週足Pivot + 日足Pivot
// 週足は InpPivotWeekly / InpPivotWeekly_MaxTF を見る
// 日足は InpPivotDaily / InpPivotDaily_MaxTF を見る
// 今の時間足が MaxTF より大きい時間足なら、そのPivotは出さない
void DrawPivotLines()
  {
   // Bボタン OFFなら、線を全部消して終わり
   if(!g_pivotOn)
     {
      ObjectsDeleteAll(0, "CCOMP_Pivot_");
      g_pivotBarTime = 0;
      g_pivotCacheSymbol = "";
      return;
     }

   // Pivotキャッシュ：通貨・時間足・足の時間が同じなら、計算しない
   // 週足・日足Pivotは前日・前週の確定足から作るから、同じ足の中では変わらない
   datetime curBarTime = iTime(_Symbol, (ENUM_TIMEFRAMES)_Period, 0);
   if(curBarTime == g_pivotBarTime && g_pivotCacheSymbol == _Symbol && g_pivotCacheTF == (ENUM_TIMEFRAMES)_Period)
      return;

   int curSec = PeriodSeconds((ENUM_TIMEFRAMES)_Period);

   // --- 週足Pivot ---
   // 週足Pivotを出す設定で、今の時間足が MaxTF 以下なら出す
   if(InpPivot_Weekly && curSec <= PeriodSeconds(InpPivotWeekly_MaxTF))
     {
      double wHigh = iHigh(_Symbol, PERIOD_W1, 1);
      double wLow = iLow(_Symbol, PERIOD_W1, 1);
      double wClose = iClose(_Symbol, PERIOD_W1, 1);
      if(wHigh > 0.0 && wLow > 0.0 && wClose > 0.0)
        {
         double wp = (wHigh + wLow + wClose) / 3.0;
         double wr1 = 2.0 * wp - wLow;
         double ws1 = 2.0 * wp - wHigh;
         double wr2 = wp + (wHigh - wLow);
         double ws2 = wp - (wHigh - wLow);

         string wNames[5];
         double wPrices[5];
         color  wCols[5];
         wNames[0] = "W_P";  wPrices[0] = wp;  wCols[0] = clrWhite;
         wNames[1] = "W_R1"; wPrices[1] = wr1; wCols[1] = clrLightCoral;
         wNames[2] = "W_R2"; wPrices[2] = wr2; wCols[2] = clrRed;
         wNames[3] = "W_S1"; wPrices[3] = ws1; wCols[3] = clrLightGreen;
         wNames[4] = "W_S2"; wPrices[4] = ws2; wCols[4] = clrLime;

         for(int k = 0; k < 5; k++)
           {
            if(wPrices[k] <= 0.0) continue;
            string obj = "CCOMP_Pivot_" + wNames[k];
            if(ObjectFind(0, obj) < 0)
               ObjectCreate(0, obj, OBJ_HLINE, 0, 0, wPrices[k]);
            ObjectSetDouble(0, obj, OBJPROP_PRICE, wPrices[k]);
            ObjectSetInteger(0, obj, OBJPROP_COLOR, wCols[k]);
            ObjectSetInteger(0, obj, OBJPROP_STYLE, STYLE_DOT);
            ObjectSetInteger(0, obj, OBJPROP_WIDTH, 2);
            ObjectSetInteger(0, obj, OBJPROP_BACK, true);
            ObjectSetInteger(0, obj, OBJPROP_SELECTABLE, false);
            ObjectSetInteger(0, obj, OBJPROP_HIDDEN, true);
           }
        }
     }
   else
     {
      // 週足Pivotを出さない設定なら、週足の線だけ消す
      ObjectDelete(0, "CCOMP_Pivot_W_P");
      ObjectDelete(0, "CCOMP_Pivot_W_R1");
      ObjectDelete(0, "CCOMP_Pivot_W_R2");
      ObjectDelete(0, "CCOMP_Pivot_W_S1");
      ObjectDelete(0, "CCOMP_Pivot_W_S2");
     }

   // --- 日足Pivot ---
   // 日足Pivotを出す設定で、今の時間足が MaxTF 以下なら出す
   if(InpPivot_Daily && curSec <= PeriodSeconds(InpPivotDaily_MaxTF))
     {
      double prevHigh = iHigh(_Symbol, PERIOD_D1, 1);
      double prevLow = iLow(_Symbol, PERIOD_D1, 1);
      double prevClose = iClose(_Symbol, PERIOD_D1, 1);
      if(prevHigh > 0.0 && prevLow > 0.0 && prevClose > 0.0)
        {
         double p = (prevHigh + prevLow + prevClose) / 3.0;
         double r1 = 2.0 * p - prevLow;
         double s1 = 2.0 * p - prevHigh;
         double r2 = p + (prevHigh - prevLow);
         double s2 = p - (prevHigh - prevLow);

         string names[5];
         double prices[5];
         color  cols[5];
         names[0] = "D_P";  prices[0] = p;  cols[0] = clrWhite;
         names[1] = "D_R1"; prices[1] = r1; cols[1] = clrLightCoral;
         names[2] = "D_R2"; prices[2] = r2; cols[2] = clrRed;
         names[3] = "D_S1"; prices[3] = s1; cols[3] = clrLightGreen;
         names[4] = "D_S2"; prices[4] = s2; cols[4] = clrLime;

         for(int k = 0; k < 5; k++)
           {
            if(prices[k] <= 0.0) continue;
            string obj = "CCOMP_Pivot_" + names[k];
            if(ObjectFind(0, obj) < 0)
               ObjectCreate(0, obj, OBJ_HLINE, 0, 0, prices[k]);
            ObjectSetDouble(0, obj, OBJPROP_PRICE, prices[k]);
            ObjectSetInteger(0, obj, OBJPROP_COLOR, cols[k]);
            ObjectSetInteger(0, obj, OBJPROP_STYLE, STYLE_DOT);
            ObjectSetInteger(0, obj, OBJPROP_WIDTH, 1);
            ObjectSetInteger(0, obj, OBJPROP_BACK, true);
            ObjectSetInteger(0, obj, OBJPROP_SELECTABLE, false);
            ObjectSetInteger(0, obj, OBJPROP_HIDDEN, true);
           }
        }
     }
   else
     {
      // 日足Pivotを出さない設定なら、日足の線だけ消す
      ObjectDelete(0, "CCOMP_Pivot_D_P");
      ObjectDelete(0, "CCOMP_Pivot_D_R1");
      ObjectDelete(0, "CCOMP_Pivot_D_R2");
      ObjectDelete(0, "CCOMP_Pivot_D_S1");
      ObjectDelete(0, "CCOMP_Pivot_D_S2");
     }

   // 古い名前の線が残っていたら消す（前の版の P / R1 / R2 / S1 / S2）
   ObjectDelete(0, "CCOMP_Pivot_P");
   ObjectDelete(0, "CCOMP_Pivot_R1");
   ObjectDelete(0, "CCOMP_Pivot_R2");
   ObjectDelete(0, "CCOMP_Pivot_S1");
   ObjectDelete(0, "CCOMP_Pivot_S2");

   // 計算完了：今の足を覚える
   g_pivotBarTime = curBarTime;
   g_pivotCacheSymbol = _Symbol;
   g_pivotCacheTF = (ENUM_TIMEFRAMES)_Period;
  }
  
void UpdateAndDraw()
  {
   datetime nowT = TimeCurrent();

   for(int i = 0; i < g_scanTotal; i++)
     {
      CCOMP_STATE oldState = g_scan[i].state;
      bool hadActiveTransition = g_verification[i].active;
      bool updated = CCOMP_UpdateInstance(g_scan[i]);
      // clean-5：発射→戻り圧縮を、覚える
      // 前が発射で、今が強圧・超圧なら、戻り圧縮
      // 前が発射で、今が発射のままなら、まだ戻ってない
      // NORMALになったら、リセット
      if(updated)
        {
         if(oldState == CCOMP_TRANSITION &&
            (g_scan[i].state == CCOMP_STRONG_COMPRESSION || g_scan[i].state == CCOMP_TIGHT_COMPRESSION))
           {
            g_returnComp[i] = true;
            g_returnCompBars[i] = 3; // 戻ってから、3本だけ、残す
           }
         else if(g_scan[i].state == CCOMP_STRONG_COMPRESSION || g_scan[i].state == CCOMP_TIGHT_COMPRESSION)
           {
            // 戻り圧縮のまま、新しい足が来たら、1本減らす
            if(g_returnComp[i] && g_returnCompBars[i] > 0)
              {
               g_returnCompBars[i]--;
               if(g_returnCompBars[i] <= 0)
                  g_returnComp[i] = false; // 3本過ぎたら、普通の強圧・超圧に戻す
              }
           }
         else if(g_scan[i].state == CCOMP_TRANSITION)
           {
            g_returnComp[i] = false;
            g_returnCompBars[i] = 0;
           }
         else if(g_scan[i].state == CCOMP_NORMAL)
           {
            g_returnComp[i] = false;
            g_returnCompBars[i] = 0;
           }
        }
      if(updated)
        {
         datetime closedBarTime = g_scan[i].lastBarTime;
         bool firstUpdateAfterInit = !g_hasUpdatedSinceInit[i];

         if(g_scan[i].state == CCOMP_TRANSITION)
           {
            g_transitionHoldRemaining[i] = MathMax(1, InpTransitionDisplayHoldBars) + 1;
           }
         else if(g_transitionHoldRemaining[i] > 0 && !firstUpdateAfterInit)
           {
            g_transitionHoldRemaining[i]--;
           }
         SaveTransitionHoldState(i);
         g_hasUpdatedSinceInit[i] = true;

         if(hadActiveTransition && !firstUpdateAfterInit)
            VerificationUpdateTransition(i);

         if(g_scan[i].state == CCOMP_TRANSITION && oldState != CCOMP_TRANSITION)
           {
            if(g_verification[i].active && g_verification[i].startTime != closedBarTime)
               JudgeAndFinishTransition(i);

            if(InpEnableOutcomeJudge && !g_verification[i].active)
              {
               g_verification[i].active = true;
               g_verification[i].startTime = closedBarTime;
               g_verification[i].startPrice = iClose(g_scan[i].symbol, g_scan[i].tf, 1);
               g_verification[i].maxHigh = g_verification[i].startPrice;
               g_verification[i].minLow = g_verification[i].startPrice;
               g_verification[i].barsElapsed = 0;
               g_verification[i].startScore = g_scan[i].score;
               double atrBuf[1];
               g_verification[i].startATR = (CopyBuffer(g_scan[i].atrHandle, 0, 1, 1, atrBuf) == 1 ? atrBuf[0] : 0.0);
               g_verification[i].hitDir = 0;
               g_verification[i].reverted = false;
              }
           }
        }
     }

   // EMA v2.0: symbolごとに1回計算（3スロープ期間 + M15対応）をここで実行

if(InpEMAAlignEnable)
  {
   for(int si = 0; si < g_symbolCount; si++)
     {
      EMA_ALIGN_Result tmp;
      ZeroMemory(tmp); // ← ゴミを消す
      // 成功したときだけ、上書きする。失敗したら、前のいい結果を残す
      if(EMA_AlignCompute(g_symbols[si], InpEMAAlignPeriod,
                    InpEMAAlignSlopeBarsShort, InpEMAAlignSlopeBarsMed, InpEMAAlignSlopeBarsLong,
                    InpEMAAlignUseD1, InpEMAAlignUseH4, InpEMAAlignUseM15,
                    tmp))
        {
         g_emaAlign[si] = tmp;
         EMA_AlignSaveGV(g_symbols[si], tmp); // ← これを足す
        }
      // 失敗したら、何もしない → 前の数字が、残る
     }
   } // ← if(InpEMAAlignEnable) の、終わり
   
   // H4フィルターの状態を、更新する
   for(int si2 = 0; si2 < g_symbolCount; si2++)
      H4FilterUpdate(si2);
   // A-3：H4レンジの状態を、更新する
   for(int siR2 = 0; siR2 < g_symbolCount; siR2++)
      H4RangeUpdate(siR2);  
   // STEP P3：Pivotを、通貨ごとに、計算する。表示は、まだしない
   for(int siP2 = 0; siP2 < g_symbolCount; siP2++)
      PIVOT_Compute(g_symbols[siP2], g_pivot[siP2]); 
     
    // 30.14 STEP 2-3：H1 200EMA順位を、作る
   datetime h1BarTime = iTime(_Symbol, PERIOD_H1, 1);
   g_strength.Reset(h1BarTime);
   for(int si3 = 0; si3 < g_symbolCount; si3++)
     {
      string sym3 = g_symbols[si3];
      if(StringLen(sym3) != 6) continue; // GOLD / BTC / US30 / Nasdaq は、飛ばす
      // SymbolSelectのスキップ：もう MarketWatch に、あるなら、呼ばない
      if(!SymbolInfoInteger(sym3, SYMBOL_SELECT))
      SymbolSelect(sym3, true);
      string base3 = StringSubstr(sym3, 0, 3);
      string quote3 = StringSubstr(sym3, 3, 3);
      double price3 = iClose(sym3, PERIOD_H1, 1);
      if(price3 <= 0.0) continue;
      int h3 = g_h1EMAHandles[si3];
      if(h3 == INVALID_HANDLE) continue;
      if(BarsCalculated(h3) < 201) continue; // まだ計算中なら、待つ
      double emaBuf3[1];
      if(CopyBuffer(h3, 0, 1, 1, emaBuf3) != 1) continue;
      double atrBuf3[1];
      double atr3 = 0.0;
      int hATR3 = g_h1ATRHandles[si3];
      if(hATR3 != INVALID_HANDLE && CopyBuffer(hATR3, 0, 1, 1, atrBuf3) == 1)
         atr3 = atrBuf3[0];
      g_strength.AddPairResult(base3, quote3, price3, emaBuf3[0], atr3);
     }
     g_strength.Finalize();   
     
   EVT_Refresh();
   REL_Update();

   if(TDS_Enable)
     {
      for(int i = 0; i < g_scanTotal; i++)
        {
         if(!g_scan[i].ready || g_scan[i].lastBarTime == g_tdBar[i]) continue;
         if(TDS_Compute(g_scan[i].symbol, g_scan[i].tf, g_td[i]))
            g_tdBar[i] = g_scan[i].lastBarTime;
        }
     }

   if(ICH_Enable)
     {
      for(int i = 0; i < g_scanTotal; i++)
        {
         if(!g_scan[i].ready || g_scan[i].lastBarTime == g_ichBar[i]) continue;
         if(ICH_Compute(g_scan[i].symbol, g_scan[i].tf, g_ich[i]))
            g_ichBar[i] = g_scan[i].lastBarTime;
        }
     }

   if(HARM_Enable)
     {
      for(int i = 0; i < g_scanTotal; i++)
        {
         if(!g_scan[i].ready || g_scan[i].lastBarTime == g_harmBar[i]) continue;
         HARM_Compute(g_scan[i].symbol, g_scan[i].tf, g_harm[i]);
         g_harmBar[i] = g_scan[i].lastBarTime;
        }
     }

   // 出来高エンジンの計算ループ追加
   for(int i = 0; i < g_scanTotal; i++) 
   {
      if(!g_scan[i].ready) continue;
      VOL_Compute(g_scan[i].symbol, g_scan[i].tf, g_vol[i]); // 1秒ごとに毎回実行される
   }

   // TTM Squeezeエンジンの計算ループ追加 (追加)
   for(int i = 0; i < g_scanTotal; i++)
     {
      if(!g_scan[i].ready) continue;
      TTM_Compute(g_scan[i].symbol, g_scan[i].tf, g_ttm[i]);
     }

   // RSIダイバージェンスエンジンの計算ループ（追加）
   for(int i = 0; i < g_scanTotal; i++)
     {
      if(!g_scan[i].ready) continue;
      RSI_Compute(g_scan[i].symbol, g_scan[i].tf, g_rsi[i]);
     }

   // Supertrendエンジンの計算ループ（追加）
   for(int i = 0; i < g_scanTotal; i++)
     {
      if(!g_scan[i].ready) continue;
      ST_Compute(g_scan[i].symbol, g_scan[i].tf, g_st[i]);
     }

   // Donchianエンジンの計算ループ（追加）
   for(int i = 0; i < g_scanTotal; i++)
     {
      if(!g_scan[i].ready) continue;
      DON_Compute(g_scan[i].symbol, g_scan[i].tf, g_don[i]);
     }

   if(WLF_Enable)
     {
      for(int i = 0; i < g_scanTotal; i++)
        {
         if(!g_scan[i].ready || g_scan[i].lastBarTime == g_wlfBar[i]) continue;
         if(WLF_Compute(g_scan[i].symbol, g_scan[i].tf, g_wlf[i]))
            g_wlfBar[i] = g_scan[i].lastBarTime;
        }

      for(int i = 0; i < g_scanTotal; i++)
        {
         if(!WLF_IsConfirmed(g_wlf[i])) continue;

         int ps = PeriodSeconds(g_scan[i].tf);
         datetime closeT = g_scan[i].lastBarTime + ps;
         double px = iClose(g_scan[i].symbol, g_scan[i].tf, 1);
         if(px <= 0.0 || g_wlf[i].atr <= 0.0) continue;

         bool tdAlign = (TDS_Enable && g_td[i].ready && g_td[i].recent && g_td[i].recentDir == -g_wlf[i].dir);
         bool revBar  = (g_wlf[i].pinBar || g_wlf[i].engulf);
         double p5key = (double)g_wlf[i].t5;

         string feat = WLF_Feat(g_wlf[i]) + ";comp_state=" + CCOMP_StateShort(g_scan[i].state)
                     + ";comp_score=" + IntegerToString(g_scan[i].score);
         if(TDS_Enable && g_td[i].ready)
            feat += ";" + TDS_Feat(g_td[i]) + ";td_align=" + (tdAlign ? "1" : "0");
         if(ICH_Enable && g_ich[i].ready)
            feat += ";" + ICH_Feat(g_ich[i]);
         if(RSI_Enable && g_rsi[i].ready)
            feat += ";" + RSI_Feat(g_rsi[i]);

         if(SLG_IsOn())
           {
            if(SAL_FireOnce(GVKey(i, "LW"), p5key))
               SLG_LogEvent("WOLFE5", g_scan[i].symbol, g_scan[i].tf, closeT, px, g_wlf[i].atr, feat);
            if(tdAlign && SAL_FireOnce(GVKey(i, "LWT"), p5key))
               SLG_LogEvent("WOLFE5+TD", g_scan[i].symbol, g_scan[i].tf, closeT, px, g_wlf[i].atr, feat);
            if(tdAlign && revBar && SAL_FireOnce(GVKey(i, "LWP"), p5key))
               SLG_LogEvent("WOLFE5+TD+PIN", g_scan[i].symbol, g_scan[i].tf, closeT, px, g_wlf[i].atr, feat);
           }
        }
     }

   {
      int totalImm = g_symbolCount * g_tfCount;
      ArrayResize(g_immScore, totalImm);
      ArrayResize(g_immAct,   totalImm);
      ArrayResize(g_immUp,    totalImm);
      for(int ti = 0; ti < g_tfCount; ti++)
         for(int si = 0; si < g_symbolCount; si++)
           {
            int idx = si * g_tfCount + ti;
            int k   = ti * g_symbolCount + si;
            g_immScore[k] = g_scan[idx].ready ? g_scan[idx].score : 0;
            g_immAct[k]   = (nowT < g_spikeUntil[idx]);
            g_immUp[k]    = g_spikeUp[idx];
           }
   }

   for(int i = 0; i < g_scanTotal; i++)
     {
      if(!g_scan[i].ready || g_scan[i].state != CCOMP_TRANSITION) continue;

      int ps = PeriodSeconds(g_scan[i].tf);
      datetime closeT = g_scan[i].lastBarTime + ps;
      double px = iClose(g_scan[i].symbol, g_scan[i].tf, 1);
      if(px <= 0.0) continue;
      double atrAbs = g_scan[i].atrPct / 100.0 * px;

      REL_Result rrT;
      EVT_Info   evT;
      ComputeRowImminence(i, rrT, evT);

      if(SLG_IsOn() && g_scan[i].lastBarTime != g_lastTransitionLogBar[i])
        {
         g_lastTransitionLogBar[i] = g_scan[i].lastBarTime;
         string feat = StringFormat("score=%d;delta=%d;age=%d;atr_p=%.0f;bb_p=%.0f;rng_p=%.0f;adx=%.1f;kc=%d;nr=%d;imm=%.0f",
                                    g_scan[i].score, g_scan[i].delta, g_scan[i].age,
                                    g_scan[i].atrPctile, g_scan[i].bbPctile, g_scan[i].rangePctile,
                                    g_scan[i].adxValue, g_scan[i].kcSqueeze ? 1 : 0, g_scan[i].isNR ? 1 : 0,
                                    rrT.pct);
        // STEP 3-1：TRANSITIONの、ログに、通貨強さの差 + H4レンジ + 時間帯を、足す
         {
          // 通貨強さの差：base - quote。+なら、baseが、強い
          double csDiff = 0.0;
          string symL = g_scan[i].symbol;
          if(StringLen(symL) == 6 && g_strength.IsReady())
            {
             string baseL = StringSubstr(symL, 0, 3);
             string quoteL = StringSubstr(symL, 3, 3);
             csDiff = g_strength.GetScoreByCurrency(baseL) - g_strength.GetScoreByCurrency(quoteL);
            }
          // H4レンジ：2=強いレンジ / 1=レンジ注意 / 0=トレンド
          int siL = i / g_tfCount;
          int h4L = (siL >= 0 && siL < g_symbolCount) ? g_h4RangeState[siL] : -1;
          int h4DirL = (siL >= 0 && siL < g_symbolCount) ? g_h4RangeDir[siL] : 0;
          feat += StringFormat(";cs_diff=%.0f;h4=%d;h4dir=%d;session=%s",
                               csDiff, h4L, h4DirL, JSTSessionCode());
         }
         if(TDS_Enable && g_td[i].ready)
            feat += ";" + TDS_Feat(g_td[i]);
         if(ICH_Enable && g_ich[i].ready)
            feat += ";" + ICH_Feat(g_ich[i]);
         if(StringLen(feat) > 0) feat += ";";
         feat += VOL_Feat(g_vol[i]);
         if(StringLen(feat) > 0) feat += ";";
         feat += TTM_Feat(g_ttm[i]);
         if(StringLen(feat) > 0) feat += ";";
         feat += RSI_Feat(g_rsi[i]);
         if(StringLen(feat) > 0) feat += ";";
         feat += ST_Feat(g_st[i]);
         if(StringLen(feat) > 0) feat += ";";
         feat += DON_Feat(g_don[i]);

         if(InpEMAAlignEnable)
           {
            int siEMA = i / g_tfCount;
            if(siEMA >= 0 && siEMA < g_symbolCount && g_emaAlign[siEMA].ready)
               feat += ";" + EMA_AlignFeat(g_emaAlign[siEMA]);
           }

         SLG_LogEvent("TRANSITION", g_scan[i].symbol, g_scan[i].tf, closeT, px, atrAbs, feat);
        }

      if(SAL_OnTransition && nowT <= closeT + 2 * ps &&
         SAL_FireOnce(GVKey(i, "AT"), (double)g_scan[i].lastBarTime))
        {
         SAL_Queue(StringFormat("【圧縮解除】%s %s TRANSITION Score%d(Δ%+d)",
                                g_scan[i].symbol, TFName(g_scan[i].tf), g_scan[i].score, g_scan[i].delta));
        }
     }

   if(SLG_IsOn())
     {
      for(int i = 0; i < g_scanTotal; i++)
        {
         if(!g_scan[i].ready || g_scan[i].lastBarTime == g_baseBar[i]) continue;
         g_baseBar[i] = g_scan[i].lastBarTime;

         int tfSecB = PeriodSeconds(g_scan[i].tf);
         bool compB = (g_scan[i].state == CCOMP_COMPRESSION || g_scan[i].state == CCOMP_STRONG_COMPRESSION
                       || g_scan[i].state == CCOMP_TIGHT_COMPRESSION);
         bool takeA = SLG_Sample(g_scan[i].symbol, tfSecB, g_scan[i].lastBarTime, SLG_BaseRate, 1);
         bool takeB = compB && SLG_Sample(g_scan[i].symbol, tfSecB, g_scan[i].lastBarTime, SLG_BaseCompRate, 2);

         if(!takeA && !takeB) continue;

         double pxB = iClose(g_scan[i].symbol, g_scan[i].tf, 1);
         if(pxB <= 0.0) continue;
         double atrB = g_scan[i].atrPct / 100.0 * pxB;
         datetime closeB = g_scan[i].lastBarTime + tfSecB;
         string featB = StringFormat("score=%d;state=%s;delta=%d;age=%d",
                                     g_scan[i].score, CCOMP_StateShortText(g_scan[i].state), g_scan[i].delta, g_scan[i].age);
         if(takeA) SLG_LogEvent("BASE", g_scan[i].symbol, g_scan[i].tf, closeB, pxB, atrB, featB);
         if(takeB) SLG_LogEvent("BASE_COMP", g_scan[i].symbol, g_scan[i].tf, closeB, pxB, atrB, featB);
        }
     }

   if(UseSpikeOverride)
     {
      for(int i = 0; i < g_scanTotal; i++)
        {
         if(!g_scan[i].ready) continue;

         if(g_suppressed[i] && g_scan[i].state == CCOMP_NORMAL)
           {
            g_suppressed[i] = false;
            SaveSuppressed(i, false);
           }

         if(g_scan[i].state == CCOMP_NORMAL && !SpikeShowAlways) continue;

         SMD_SpikeInfo sp;
         if(!SMD_CheckSpikeV2(g_scan[i].symbol, g_scan[i].tf, g_scan[i].atrHandle, sp))
            continue;

         if(SLG_IsOn() && (sp.v1Spike || sp.isSpike) && sp.atrAvg > 0.0)
           {
            double pxV = SymbolInfoDouble(g_scan[i].symbol, SYMBOL_BID);
            if(pxV > 0.0)
              {
               string featV = StringFormat("dir=%s;atr_ratio=%.2f;z_robust=%.2f;v1=%d;v2=%d",
                                           sp.isUp ? "up" : "down", sp.atrRatio, sp.robustZ,
                                           sp.v1Spike ? 1 : 0, sp.isSpike ? 1 : 0);
               if(sp.v1Spike && EpisodeFire(i, "SV1", nowT))
                  SLG_LogEvent("SPIKE_V1", g_scan[i].symbol, g_scan[i].tf, nowT, pxV, sp.atrAvg, featV);
               if(sp.isSpike && EpisodeFire(i, "SV2", nowT))
                  SLG_LogEvent("SPIKE_V2", g_scan[i].symbol, g_scan[i].tf, nowT, pxV, sp.atrAvg, featV);
              }
           }

         bool   isSp  = UseSpikeV2 ? sp.isSpike : sp.v1Spike;
         bool   isUp  = sp.isUp;
         double ratio = UseSpikeV2 ? sp.atrRatio : sp.atrRatioV1;
         double z     = UseSpikeV2 ? sp.robustZ  : sp.rocZ;

         if(isSp)
           {
            bool newEpisode = !(nowT < g_spikeUntil[i]);

            g_spikeUntil[i] = nowT + SpikeHoldBars * PeriodSeconds(g_scan[i].tf);
            g_spikeUp[i]    = isUp;
            g_spikeRatio[i] = ratio;
            g_spikeZ[i]     = z;
            SaveSpikeState(i);
            if(g_scan[i].state != CCOMP_NORMAL)
              {
               g_suppressed[i] = true;
               SaveSuppressed(i, true);
              }

            if(newEpisode)
              {
               if(SAL_OnSpike)
                  SAL_Queue(StringFormat("【急変】%s %s %s ATR比%.1f Z%+.1f",
                                         g_scan[i].symbol, TFName(g_scan[i].tf), isUp ? "上昇" : "下落",
                                         ratio, z));

               double px = SymbolInfoDouble(g_scan[i].symbol, SYMBOL_BID);
               string featS = StringFormat("dir=%s;atr_ratio=%.2f;z_robust=%.2f", isUp ? "up" : "down", ratio, z);

               if(InpEMAAlignEnable)
                 {
                  int siEMA = i / g_tfCount;
                  if(siEMA >= 0 && siEMA < g_symbolCount && g_emaAlign[siEMA].ready)
                     featS += ";" + EMA_AlignFeat(g_emaAlign[siEMA]);
                 }

               if(SLG_IsOn())
                  SLG_LogEvent("SPIKE", g_scan[i].symbol, g_scan[i].tf, nowT, px, sp.atrAvg, featS);
              }
           }
        }
     }

   if(UseWickDetector)
     {
      for(int si = 0; si < g_symbolCount; si++)
        {
         for(int ti = 0; ti < g_wickTfCount; ti++)
           {
            string sym = g_symbols[si];
            ENUM_TIMEFRAMES tf = g_wickTfList[ti];

            WICK_Info wick;
            if(!WICK_Check(sym, tf, 1, WickRangeMult, WickMinRatio, wick)) continue;

            datetime barTime = iTime(sym, tf, 1);

            bool duplicate = false;
            for(int h = 0; h < g_wickHistoryCount; h++)
              {
               if(g_wickHistory[h].symbol == sym &&
                  g_wickHistory[h].tf == tf &&
                  g_wickHistory[h].barTime == barTime)
                  { duplicate = true; break; }
              }
            if(duplicate) continue;

            if(g_wickHistoryCount >= WickMaxHistory)
              {
               for(int h = WickMaxHistory - 1; h > 0; h--)
                  g_wickHistory[h] = g_wickHistory[h - 1];
              }
            else
              {
               for(int h = g_wickHistoryCount; h > 0; h--)
                  g_wickHistory[h] = g_wickHistory[h - 1];
               g_wickHistoryCount++;
              }

            g_wickHistory[0].symbol     = sym;
            g_wickHistory[0].tf         = tf;
            g_wickHistory[0].barTime    = barTime;
            g_wickHistory[0].isUpper    = wick.isUpper;
            g_wickHistory[0].wickRatio  = wick.wickRatio;
            g_wickHistory[0].multiplier = wick.multiplier;

            if(SLG_IsOn())
              {
               double px = iClose(sym, tf, 1);
               SLG_LogEvent("WICK", sym, tf, barTime, px, wick.totalRange, WICK_Feat(wick));
              }

            if(WickAlertOn)
               SAL_Queue(StringFormat("【髭検知】%s %s %s髭 割合%.0f%% 倍率%.1f",
                                      sym, TFName(tf), wick.isUpper ? "上" : "下",
                                      wick.wickRatio * 100, wick.multiplier));
           }
        }
     }

   int    candIdx[];
   double candKey[];
   int    candKind[];
   ArrayResize(candIdx, g_scanTotal * 3);
   ArrayResize(candKey, g_scanTotal * 3);
   ArrayResize(candKind, g_scanTotal * 3);
   int n = 0;
   int nSpike = 0;
   int nWolfe = 0;
   int nHarm = 0;

   for(int i = 0; i < g_scanTotal; i++)
     {
      if(!g_scan[i].ready) continue;

      if(UseSpikeOverride && nowT < g_spikeUntil[i])
        {
         if(!PassFilter(1, CCOMP_NORMAL)) continue;
         candIdx[n]  = i;
         candKind[n] = 1;
         candKey[n]  = 200.0 + MathMin(g_spikeRatio[i], 50.0);
         n++;
         nSpike++;
         continue;
        }

      if(UseSpikeOverride && g_suppressed[i]) continue;

      CCOMP_STATE dispState = DisplayStateForRow(i);

      if(!ShouldDisplay(dispState))
        {
         if(g_filterMode == 6)
           {
            continue;
           }
         if(WLF_Enable && g_wlf[i].ready && g_wlf[i].found)
           {
            double wk = 4.0;
            if(TDS_Enable && g_td[i].ready && g_td[i].recent && g_td[i].recentDir == -g_wlf[i].dir) wk += 0.6;
            if(g_wlf[i].pinBar || g_wlf[i].engulf) wk += 0.3;
            candIdx[n]  = i;
            candKind[n] = 2;
            candKey[n]  = wk;
            n++;
            nWolfe++;
           }
         // ハーモニック：ウォルフと、同じで、一覧に、出す
         if(HARM_Enable && g_harm[i].ready && g_harm[i].found)
           {
            candIdx[n]  = i;
            candKind[n] = 3;
            candKey[n]  = 3.0;
            n++;
            nHarm++;
           }
         continue;
        }
      if(!PassFilter(0, dispState)) continue;

      // H4フィルター A1：圧縮・発射だけ、切る。急変・ウォルフは、そのまま      
      if(InpH4EMA_DirectionFilter)
        {
         int siF = i / g_tfCount;
         int fState = (siF >= 0 && siF < g_symbolCount) ? g_h4FilterState[siF] : 0;
         if(fState == 0) continue; // なし → 全部、消す

         // EMA ONのときだけ、EMAの方向も、見る
         // EMA OFFのときは、フィルターの状態だけで、決める
         if(InpEMAAlignEnable)
           {
            int eDir = (siF >= 0 && siF < g_symbolCount) ? g_emaAlign[siF].dir : 0;
            if(fState == 1 && eDir != 1) continue; // 買いのみ → 売りは、消す
            if(fState == -1 && eDir != -1) continue; // 売りのみ → 買いは、消す
           }
         // EMA OFFのときは、ここで、終わり。fStateだけで、通る
        }

      candIdx[n]  = i;
      candKind[n] = 0;
      double baseKey = (double)g_scan[i].score;
      if(SortByImminence)
        {
         REL_Result rrK;
         EVT_Info   evK;
         ComputeRowImminence(i, rrK, evK);
         baseKey = rrK.pct / 12.5;
        }
     candKey[n]  = (dispState == CCOMP_TRANSITION) ? (100.0 + TransitionRankingScore_STEP4(i)) : baseKey;
      // 連鎖：同じ通貨ペアで、圧縮している時間足が多いほど、上に持ってくる
      // M30だけ圧縮 = +0、M30+M5圧縮 = +50、3つ以上圧縮 = +80
      int cascade = CascadeCount(g_scan[i].symbol);
      if(cascade >= 3) candKey[n] += 80.0;
      else if(cascade == 2) candKey[n] += 50.0;
      if(HARM_Enable && g_harm[i].found) nHarm++;
      n++;
     }

   for(int a = 0; a < n - 1; a++)
     {
      int best = a;
      for(int b = a + 1; b < n; b++)
        {
         if(candKey[b] > candKey[best])
            best = b;
         else if(candKey[b] == candKey[best])
           {
            int pb = PeriodSeconds(g_scan[candIdx[b]].tf);
            int pBest = PeriodSeconds(g_scan[candIdx[best]].tf);
            if(pb < pBest)
               best = b;
            else if(pb == pBest && g_scan[candIdx[b]].symbol < g_scan[candIdx[best]].symbol)
               best = b;
           }
        }
      if(best != a)
        {
         double tk = candKey[a];  candKey[a]  = candKey[best];  candKey[best]  = tk;
         int    ti = candIdx[a];  candIdx[a]  = candIdx[best];  candIdx[best]  = ti;
         int    tn = candKind[a]; candKind[a] = candKind[best]; candKind[best] = tn;
        }
     }

   // 40行が限界。ページで、めくる
   // フィルタが変わったら、1ページ目に、戻る（ボタンのところで、やる）
   int pageStart = g_page * MaxRows;
   if(pageStart >= n && n > 0) { g_page = 0; pageStart = 0; } // ページが、行き過ぎたら、1ページ目に、戻る
   int pageEnd = MathMin(n, pageStart + MaxRows);
   int shown = pageEnd - pageStart;

   int totalPages = (n + MaxRows - 1) / MaxRows;
   if(totalPages < 1) totalPages = 1;
   string title = StringFormat("CCompression Scanner (v1.52) [%d/%dページ %d件中 %d〜%d件] (圧縮%d件 急変%d件 ウォルフ%d件 ハーモニック%d件 / 全%d組)",
                               g_page + 1, totalPages, n, (n == 0 ? 0 : pageStart + 1), pageEnd,
                               n - nSpike - nWolfe, nSpike, nWolfe, nHarm, g_scanTotal);
   
      // 30.14 STEP 2-4：タイトルに、通貨強さの、1位と8位だけ、出す
   if(g_strength.IsReady())
      title += StringFormat(" [通貨強さ 1位 %s %.0f / 8位 %s %.0f]",
                            g_strength.GetCurrency(0), g_strength.GetScoreByRank(0),
                            g_strength.GetCurrency(7), g_strength.GetScoreByRank(7));
   
   {
      string tname = "CCOMP_Scan_Title";
      if(ObjectFind(0, tname) < 0)
        {
         ObjectCreate(0, tname, OBJ_LABEL, 0, 0, 0);
         ObjectSetInteger(0, tname, OBJPROP_FONTSIZE, 10);
         ObjectSetString(0, tname, OBJPROP_FONT, "Consolas");
         ObjectSetInteger(0, tname, OBJPROP_SELECTABLE, false);
         ObjectSetInteger(0, tname, OBJPROP_BACK, false);
         ObjectSetInteger(0, tname, OBJPROP_CORNER, CORNER_LEFT_UPPER);
         ObjectSetInteger(0, tname, OBJPROP_ANCHOR, ANCHOR_LEFT_UPPER);
        }
      ObjectSetInteger(0, tname, OBJPROP_XDISTANCE, PanelX);
      ObjectSetInteger(0, tname, OBJPROP_YDISTANCE, PanelY);
      ObjectSetString(0, tname, OBJPROP_TEXT, title);
      ObjectSetInteger(0, tname, OBJPROP_COLOR, clrWhite);
   }

  // 30.14 STEP 2-5：通貨強さを、タイトルの下に、別行で出す
  {
      string sname = "CCOMP_Scan_Strength";
      if(ObjectFind(0, sname) < 0)
        {
         ObjectCreate(0, sname, OBJ_LABEL, 0, 0, 0);
         ObjectSetInteger(0, sname, OBJPROP_FONTSIZE, 10);
         ObjectSetString(0, sname, OBJPROP_FONT, "Consolas");
         ObjectSetInteger(0, sname, OBJPROP_SELECTABLE, false);
         ObjectSetInteger(0, sname, OBJPROP_BACK, false);
         ObjectSetInteger(0, sname, OBJPROP_CORNER, CORNER_LEFT_UPPER);
         ObjectSetInteger(0, sname, OBJPROP_ANCHOR, ANCHOR_LEFT_UPPER);
        }
      string stxt = "通貨強さ：計算中...";
      if(g_strength.IsReady())
        {
         stxt = StringFormat("通貨強さ H1 200EMA：1位 %s %.0f / 2位 %s %.0f / 8位 %s %.0f",
                             g_strength.GetCurrency(0), g_strength.GetScoreByRank(0),
                             g_strength.GetCurrency(1), g_strength.GetScoreByRank(1),
                             g_strength.GetCurrency(7), g_strength.GetScoreByRank(7));

         // 一番差が大きいペア：1位 - 8位
         string strongC = g_strength.GetCurrency(0);
         string weakC = g_strength.GetCurrency(7);
         double maxDiff = g_strength.GetScoreByRank(0) - g_strength.GetScoreByRank(7);

         // 1位+8位 / 8位+1位 の、どっちが、監視リストに、あるか、探す
         string pair1 = strongC + weakC;
         string pair2 = weakC + strongC;
         string maxPair = "";
         int maxDir = 0;
         for(int s = 0; s < g_symbolCount; s++)
           {
            if(g_symbols[s] == pair1) { maxPair = pair1; maxDir = 1; break; }
            if(g_symbols[s] == pair2) { maxPair = pair2; maxDir = -1; break; }
           }

         if(StringLen(maxPair) == 6)
            stxt += StringFormat(" / 最大差 %s %s %+.0f", maxPair, (maxDir > 0 ? "↑" : "↓"), maxDiff);
        }                           
      ObjectSetInteger(0, sname, OBJPROP_XDISTANCE, PanelX);
      ObjectSetInteger(0, sname, OBJPROP_YDISTANCE, PanelY + 17);
      ObjectSetString(0, sname, OBJPROP_TEXT, stxt);
      ObjectSetInteger(0, sname, OBJPROP_COLOR, clrWheat);
  }

   // チカチカ防止：行は全部さない。余った行だけ後で消す
   // ObjectsDeleteAll(0, "CCOMP_Scan_Row_");
   ArrayResize(g_rowSymbol, shown);
   ArrayResize(g_rowTF, shown);
   g_rowCount = shown;

   for(int r = 0; r < shown; r++)
     {
      int idx = candIdx[pageStart + r]; // ← ページ分、ずらす
      int kind = candKind[pageStart + r]; // ← ページ分、ずらす
      CCOMP_Instance inst = g_scan[idx];

      string tfName = EnumToString(inst.tf);
      StringReplace(tfName, "PERIOD_", "");

      string line;
      color  rowClr;
      if(kind == 1)
        {
         line = StringFormat("%-9s %-4s %-6s ATR比%.1f Z%+.1f",
            inst.symbol, tfName, g_spikeUp[idx] ? "急変↑" : "急変↓",
            g_spikeRatio[idx], g_spikeZ[idx]);
         rowClr = g_spikeUp[idx] ? SpikeUpColor : SpikeDownColor;
        }
      else if(kind == 2)
        {
         line = StringFormat("%-9s %-4s %-6s", inst.symbol, tfName, "ウォルフ");
         rowClr = (g_wlf[idx].dir > 0) ? WLF_ColorBuy : WLF_ColorSell;
        }
      else if(kind == 3)
        {
         line = StringFormat("%-9s %-4s %-6s %s", inst.symbol, tfName, "ハーモニック", g_harm[idx].patternName);
         rowClr = (g_harm[idx].direction > 0) ? clrDodgerBlue : (g_harm[idx].direction < 0 ? clrHotPink : clrWhite);
        }        
      else
        {
         CCOMP_STATE dispState = DisplayStateForRow(idx);
         rowClr = CCOMP_StateColor(dispState);

         if(dispState == CCOMP_TRANSITION)
           {
            int transitionRank = 1;
            for(int q = 0; q < r; q++)
              {
               int prevIdx = candIdx[pageStart + q];
               if(candKind[pageStart + q] == 0 && DisplayStateForRow(prevIdx) == CCOMP_TRANSITION)
                  transitionRank++;
              }

            string stateLabel;
            if(inst.state == CCOMP_TRANSITION)
               stateLabel = "発射中";
            else
              {
               int elapsed = (MathMax(1, InpTransitionDisplayHoldBars) + 1) - g_transitionHoldRemaining[idx];
               elapsed = MathMax(1, MathMin(InpTransitionDisplayHoldBars, elapsed));
               stateLabel = StringFormat("発射%d", elapsed);
              }
            stateLabel = PadToDisplayWidth(stateLabel, 6);

            // STEP 4-5 修正：S4を、行の最後から、Scoreの隣に、移す
            // 最後だと、EMA / 連鎖 / 押し戻し / 底 / H4タグで、画面の外に、押し出されるから
            // 内訳は、解説パネルに、あるから、一覧は、合計だけで、いい
            // clean-9：すっきりでは、Sc / S4 / Δ / Age を出さない
            if(g_filterMode == 6)
               line = StringFormat("#%02d %-8s %-4s %s",
                                   transitionRank, inst.symbol, tfName, stateLabel);
            else
               line = StringFormat("#%02d %-8s %-4s %s Sc%d S4=%.0f Δ%+d Age%d",
                                   transitionRank, inst.symbol, tfName, stateLabel,
                                   inst.score, TransitionRankingScore_STEP4(idx),
                                   inst.delta, inst.age); 
            // clean-8：すっきりだけ、発射行に幅チェックを足す
            if(g_filterMode == 6)
               line += PostLaunchWidthText(idx);                                                  
           }
         else
           {
            // clean-5：すっきりだけ、発射→戻り圧縮と、名前を変える
            string stateTxt5 = CCOMP_StateShortText(dispState);
            if(g_filterMode == 6 && g_returnComp[idx] &&
               (dispState == CCOMP_STRONG_COMPRESSION || dispState == CCOMP_TIGHT_COMPRESSION))
               stateTxt5 = "発射→戻り圧縮";
            // clean-9：すっきりでは、Sc / Δ / Age を出さない
            if(g_filterMode == 6)
               line = StringFormat("%-9s %-4s %-9s",
                  inst.symbol, tfName, stateTxt5);
            else
               line = StringFormat("%-9s %-4s %-9s Sc%d Δ%+d Age%d",
                  inst.symbol, tfName, stateTxt5, inst.score, inst.delta, inst.age);               
           }

         if(dispState != CCOMP_TRANSITION && (ShowImminenceInList || ShowEventInList))
           {
            REL_Result rrL;
            EVT_Info   evL;
            ComputeRowImminence(idx, rrL, evL);

            if(ShowImminenceInList && REL_Enable)
              {
               if(rrL.pct >= 75.0)
                 {
                  if(rrL.dir > 0)
                     rowClr = SpikeUpColor;
                  else if(rrL.dir < 0)
                     rowClr = SpikeDownColor;
                  else
                     rowClr = clrYellow;

                  line += StringFormat(" ★予兆%3.0f%%%s", rrL.pct, rrL.dir > 0 ? "↑" : (rrL.dir < 0 ? "↓" : ""));
                 }
               else
                 {
                  line += StringFormat("  予兆%3.0f%%%s", rrL.pct, rrL.dir > 0 ? "↑" : (rrL.dir < 0 ? "↓" : ""));
                 }
              }
           }
        }

      // clean-10：すっきりでは VOL / TTM / RSI / ST / DON を出さない
      // clean-9と同じ。すっきりは、銘柄 / 時間足 / 状態 / 幅 / H4強レンジだけ
      if(g_filterMode != 6)
        {
         // 一覧の行に出来高情報を表示
         if(VOL_ShowInList)
            line += VOL_Text(g_vol[idx]);

         // 一覧の行にTTM Squeeze情報を表示 (追加)
         if(TTM_ShowInList)
            line += TTM_Text(g_ttm[idx]);

         // RSIダイバージェンス表示（追加）
         if(RSI_ShowInList && g_rsi[idx].ready)
            line += RSI_Text(g_rsi[idx]);

         // Supertrend表示（一覧には出さない推奨設定 / ST_ShowInList が有効な場合のみ表示）
         if(ST_ShowInList)
            line += ST_Text(g_st[idx]);

         // Donchian表示（一覧には出さない推奨設定 / DON_ShowInList が有効な場合のみ表示）
         if(DON_ShowInList)
            line += DON_Text(g_don[idx]);
        }

      // EMA v2.0: 圧縮・強圧・超圧・発射・急変の全行にEMAサインを付ける
      // すっきりは、消す。一覧を、短くするため
      if(g_filterMode != 6 && InpEMAAlignEnable && (kind == 0 || kind == 1))
        {
         int siEMA = idx / g_tfCount;
         if(g_emaAlign[siEMA].ready && g_emaAlign[siEMA].dir != 0)
           {
            string emaMark;
            if(g_emaAlign[siEMA].dir > 0)
               emaMark = " ◎押し目";
            else
               emaMark = " ◎戻り";

            if(InpEMAAlignShowZone && StringLen(g_emaAlign[siEMA].zoneLabel) > 0)
               emaMark += "(" + g_emaAlign[siEMA].zoneLabel + ")";

            if(InpEMAAlignShowEQS && g_emaAlign[siEMA].eqs > 0)
               emaMark += StringFormat("[EQS%d]", g_emaAlign[siEMA].eqs);

            if(InpEMAAlignShowDivergence && g_emaAlign[siEMA].divergence != 0)
               emaMark += (g_emaAlign[siEMA].divergence > 0 ? "↗" : "↘");

               line += emaMark;
           }
        }

      // 連鎖表示：大きい時間足が圧縮のとき、小さい時間足も圧縮してたら強調
      int cascadeShow = CascadeCount(inst.symbol);
      if(g_filterMode != 6 && kind == 0 && cascadeShow >= 2)
        {
         string cascadeMark = " 連鎖";
         // 行の後ろに足す。色は、そのまま（行の色を変えない）
         line += cascadeMark + StringFormat("(%d足)", cascadeShow);
         // 連鎖してたら、行の色を明るくする（見やすくするため）
         if(cascadeShow >= 3) rowClr = clrAqua;
         else if(rowClr == clrWhite) rowClr = clrYellow;
        }

     // clean-6：すっきりでは、押し戻しを出さない。一覧を短くするため
     // すっきり以外は、今まで通り、出る
     if(g_filterMode != 6)
       {
        double push = 50.0, pull = 50.0;
        int siEMA = idx / g_tfCount;
        bool emaOk = (siEMA >= 0 && siEMA < g_symbolCount && g_emaAlign[siEMA].ready);
        if(emaOk && EMA_PullbackPctFromAlign(g_emaAlign[siEMA], push, pull))
           line += StringFormat("（押%.0f戻%.0f）", push, pull);
        else
           line += "（押し-戻し-）";
       }

     //--- 底スコアC：AIとは、別
     if(idx >= 0)
     {
      string bottomReason = "";
      int bottomScore = BottomScoreCalc(idx, bottomReason);
      if(bottomScore >= 50)
      line += StringFormat(" 反転%d", bottomScore);
      }
     // A-3：一覧の行に、H4レンジを、短く、足す
     {
      int siRangeL = idx / g_tfCount;
      if(siRangeL >= 0 && siRangeL < g_symbolCount)
        {
         int rangeStateL = g_h4RangeState[siRangeL];
         int rangeDirL = g_h4RangeDir[siRangeL];
         // clean-7：すっきりでは、H4強レンジだけ残す
         if(g_filterMode == 6)
           {
            if(rangeStateL == 2)
               line += " [H4強レンジ]";
           }
         else
         if(rangeStateL == 2)
            line += " [H4強レンジ]";
         else if(rangeStateL == 1)
            line += " [H4レンジ注意]";
         else
           {
            // トレンドのときだけ、向きを、矢印で、出す
            if(rangeDirL > 0)
               line += " [H4トレンド▲]";
            else if(rangeDirL < 0)
               line += " [H4トレンド▼]";
            else
               line += " [H4トレンド■]";
           }
        }
     }
     // STEP 1-2 修正：強い・弱いタグを、一番、前に、持ってくる
     // 後ろだと、行が長すぎて、画面の外に、行っちゃうから
     // clean-7：すっきりでは、強↑・弱↓を出さない
     if(g_filterMode != 6)
     {
      string symS = inst.symbol;
      if(StringLen(symS) == 6 && g_strength.IsReady())
        {
         string baseS = StringSubstr(symS, 0, 3);
         string quoteS = StringSubstr(symS, 3, 3);
         int baseRank = -1;
         int quoteRank = -1;
         for(int rk = 0; rk < 8; rk++)
           {
            string cur = g_strength.GetCurrency(rk);
            if(cur == baseS) baseRank = rk;
            if(cur == quoteS) quoteRank = rk;
           }
         string strTag = "";
         if(baseRank >= 0 && baseRank <= 1 && quoteRank >= 6 && quoteRank <= 7)
            strTag = "[強↑] ";
         else if(baseRank >= 6 && baseRank <= 7 && quoteRank >= 0 && quoteRank <= 1)
            strTag = "[弱↓] ";
         if(StringLen(strTag) > 0)
           {
            line = strTag + line;
            // キャッシュを、消す：前の文字と、同じだと、思われて、書き換えられないのを、防ぐ
            g_lastRowText[r] = "";
            g_lastRowColor[r] = clrNONE;
           }
        }
     }
     // AI予測を追加
     string feat = StringFormat("score=%d;delta=%d", inst.score, inst.delta);
     AI_UpdateRow(idx, kind, line, rowClr, feat);
     DrawRow(r, line, rowClr);

     g_rowSymbol[r] = inst.symbol;
     g_rowTF[r]     = inst.tf;
     }  

// 余った行を削除する（40件→10件に減ったとき、11行目〜40行目が残るのを防ぐ）
   for(int r = shown; r < MaxRows; r++)
     {
      string oldName = "CCOMP_Scan_Row_" + IntegerToString(r);
      if(ObjectFind(0, oldName) >= 0)
         ObjectDelete(0, oldName);
      if(ArraySize(g_lastRowText) > r)
        {
         g_lastRowText[r] = "";
         g_lastRowColor[r] = clrNONE;
        }
     }
     
   if(pageEnd < n)
     {
      string moreName = "CCOMP_Scan_More";
      if(ObjectFind(0, moreName) < 0)
        {
         ObjectCreate(0, moreName, OBJ_LABEL, 0, 0, 0);
         ObjectSetInteger(0, moreName, OBJPROP_FONTSIZE, 9);
         ObjectSetString(0, moreName, OBJPROP_FONT, "Consolas");
         ObjectSetInteger(0, moreName, OBJPROP_BACK, false);
         ObjectSetInteger(0, moreName, OBJPROP_CORNER, CORNER_LEFT_UPPER);
         ObjectSetInteger(0, moreName, OBJPROP_ANCHOR, ANCHOR_LEFT_UPPER);
        }
      ObjectSetInteger(0, moreName, OBJPROP_XDISTANCE, PanelX);
      ObjectSetInteger(0, moreName, OBJPROP_YDISTANCE, PanelY + 32 + shown * 16);
      ObjectSetString(0, moreName, OBJPROP_TEXT, StringFormat("...他 %d件", n - pageEnd));
      ObjectSetInteger(0, moreName, OBJPROP_COLOR, clrWheat);
     }
   else
      ObjectDelete(0, "CCOMP_Scan_More");

   // 損切り・利確ゾーンの計算と描画 (現在のチャートの通貨・時間足)
   if(EXIT_Enable)
     {
      int idxExit = -1;
      for(int i = 0; i < g_scanTotal; i++)
         if(g_scan[i].symbol == _Symbol && g_scan[i].tf == (ENUM_TIMEFRAMES)_Period) { idxExit = i; break; }

      // 方向を決める：Supertrend → AI → EMA の順
      // EMAは押し目条件が無いと0になるので、最後にする
      int exitDir = 0;
      if(idxExit >= 0 && g_st[idxExit].ready && g_st[idxExit].dir != 0)
         exitDir = g_st[idxExit].dir;

      if(exitDir == 0)
        {
         AI_Prediction tmpPred;
         if(AI_GetCurrentPrediction(tmpPred) && tmpPred.direction != 0)
            exitDir = tmpPred.direction;
        }

      if(exitDir == 0)
        {
         int siExit = -1;
         for(int s = 0; s < g_symbolCount; s++)
            if(g_symbols[s] == _Symbol) { siExit = s; break; }
         if(siExit >= 0 && g_emaAlign[siExit].ready && g_emaAlign[siExit].dir != 0)
            exitDir = g_emaAlign[siExit].dir;
        }

      if(EXIT_Debug)
         PrintFormat("[EXIT] symbol=%s tf=%s idx=%d stReady=%d stDir=%d exitDir=%d",
                     _Symbol, EnumToString((ENUM_TIMEFRAMES)_Period), idxExit,
                     (idxExit >= 0 ? (g_st[idxExit].ready ? 1 : 0) : -1),
                     (idxExit >= 0 ? g_st[idxExit].dir : 0), exitDir);

      // H4フィルター A1：EXITも、切る
      if(InpH4EMA_DirectionFilter && exitDir != 0)
        {
         int siE = -1;
         for(int s = 0; s < g_symbolCount; s++)
            if(g_symbols[s] == _Symbol) { siE = s; break; }
         int fStateE = (siE >= 0) ? g_h4FilterState[siE] : 0;
         if(fStateE == 0) exitDir = 0;              // なし → EXIT、消す
         else if(fStateE == 1 && exitDir != 1) exitDir = 0;  // 買いのみ → 売り、消す
         else if(fStateE == -1 && exitDir != -1) exitDir = 0; // 売りのみ → 買い、消す
        }

      if(exitDir != 0 && idxExit >= 0)
        {
         double atrExit = 0.0;
         double atrBufExit[1];
         if(CopyBuffer(g_scan[idxExit].atrHandle, 0, 1, 1, atrBufExit) == 1)
            atrExit = atrBufExit[0];
         // atrHandleが0なら、g_scanのatrPctから作る
         if(atrExit <= 0.0 && g_scan[idxExit].atrPct > 0.0)
           {
            double pxExit = iClose(_Symbol, (ENUM_TIMEFRAMES)_Period, 1);
            if(pxExit > 0.0) atrExit = pxExit * g_scan[idxExit].atrPct / 100.0;
           }

         double stLineExit = (g_st[idxExit].ready) ? g_st[idxExit].line : 0.0;
         double donUpExit = (g_don[idxExit].ready) ? g_don[idxExit].upper : 0.0;
         double donDnExit = (g_don[idxExit].ready) ? g_don[idxExit].lower : 0.0;

         if(EXIT_Compute(_Symbol, (ENUM_TIMEFRAMES)_Period, exitDir,
                         atrExit, stLineExit, donUpExit, donDnExit, g_exit))
           {
            double entryPrice = (exitDir > 0) ? SymbolInfoDouble(_Symbol, SYMBOL_ASK)
                                              : SymbolInfoDouble(_Symbol, SYMBOL_BID);
            // C2：TP / SL に、スプレッドを、足す
            // 買い：SLは下に、TPは上に、スプレッド分、遠くする
            // 売り：SLは上に、TPは下に、スプレッド分、遠くする
            double spreadPrice = (double)SymbolInfoInteger(_Symbol, SYMBOL_SPREAD) * _Point;
            if(spreadPrice > 0.0)
              {
               if(exitDir > 0)
                 {
                  g_exit.sl  -= spreadPrice;
                  if(g_exit.tp1 > 0.0) g_exit.tp1 += spreadPrice;
                  if(g_exit.tp2 > 0.0) g_exit.tp2 += spreadPrice;
                 }
               else if(exitDir < 0)
                 {
                  g_exit.sl  += spreadPrice;
                  if(g_exit.tp1 > 0.0) g_exit.tp1 -= spreadPrice;
                  if(g_exit.tp2 > 0.0) g_exit.tp2 -= spreadPrice;
                 }
              }
            double slPrice = g_exit.sl;

            // ★ TP1 ではなく、TP2（一番遠いターゲット）で RR を測る
            // TP1 は近いから RR が小さくて当たり前。TP1 で測ると全部消える
            double tpPrice = g_exit.tp2;
            if(tpPrice == 0.0) tpPrice = g_exit.tp1; // TP2 が無いときだけ TP1 を使う

            ENUM_RR_LEVEL rrLevel = RR_GetLevel(entryPrice, tpPrice, slPrice);

            // ★ RR不足でも EXIT_Clear() しない。前のように表示は残す
            // フィルタは「リストに出すか」ではなく「強調するか」だけに使う
            // → 前のように SL / TP が表示される
            EXIT_Draw(g_exit);

            // 確認用：なぜ消えていたか、ログに出す
            if(EXIT_Debug)
               PrintFormat("[RR] dir=%d entry=%.5f tp2=%.5f sl=%.5f RR=%.2f level=%d",
                           exitDir, entryPrice, tpPrice, slPrice,
                           RR_Calc(entryPrice, tpPrice, slPrice), (int)rrLevel);
           }
         else
            EXIT_Clear();
        }
      else
         EXIT_Clear();
     }

   DrawBBLines();
   DrawPivotLines();
   DrawDetailPanel();
   DrawWolfeChart();
   DrawHarmonicChart();
   DrawStatsPanel();
   DrawWickPanel();
   DrawWickHighlights();

   SAL_Flush();
   SLG_EvaluatePending();
   SLG_AutoReport();

   AI_UpdatePanel();

   ChartRedraw(0);
  }

int OnCalculate(const int rates_total, const int prev_calculated,
                 const datetime &time[], const double &open[], const double &high[],
                 const double &low[], const double &close[],
                 const long &tick_volume[], const long &volume[], const int &spread[])
  {
   UpdateAndDraw();
   return(rates_total);
  }

void OnTimer()
  {
   UpdateAndDraw();
  }

void OnChartEvent(const int id, const long &lparam, const double &dparam, const string &sparam)
  {
   // 掴むところをドラッグしたら、7個まとめて動く
   if(id == CHARTEVENT_OBJECT_DRAG && sparam == "CCOMP_Scan_BtnGrip")
     {
      long gx = ObjectGetInteger(0, sparam, OBJPROP_XDISTANCE);
      long gy = ObjectGetInteger(0, sparam, OBJPROP_YDISTANCE);
      g_btnPanelX = (int)gx;
      g_btnPanelY = (int)gy + 20;
      GlobalVariableSet("CCOMP_UI_BTNPANELX", (double)g_btnPanelX);
      GlobalVariableSet("CCOMP_UI_BTNPANELY", (double)g_btnPanelY);
      DrawStatsPanel();
      ChartRedraw(0);
      return;
     }

   if(id != CHARTEVENT_OBJECT_CLICK) return;

   if(sparam == "CCOMP_Wick_BtnClear")
     {
      g_wickHL_On = !g_wickHL_On;
      GlobalVariableSet("CCOMP_UI_WICKHL", g_wickHL_On ? 1.0 : 0.0);
      if(!g_wickHL_On)
         ObjectsDeleteAll(0, "CCOMP_WickHL_");
      ObjectSetInteger(0, sparam, OBJPROP_STATE, false);
      ChartRedraw(0);
      return;
     }

   if(sparam == "CCOMP_Scan_BtnFilter")
     {
      g_filterMode = (g_filterMode + 1) % 7; // 0→1→2→3→4→5→6→0
      g_page = 0; // フィルタを変えたら、1ページ目に、戻る
      GlobalVariableSet("CCOMP_UI_FILTER", (double)g_filterMode);
      UpdateAndDraw(); // 押した瞬間に一覧を再描画
      ObjectSetInteger(0, sparam, OBJPROP_STATE, false);
      return;
     }

   if(sparam == "CCOMP_Scan_BtnNext")
     {
      g_page++; // 次へ。行き過ぎたら、表示のところで、1ページ目に、戻る
      UpdateAndDraw();
      ObjectSetInteger(0, sparam, OBJPROP_STATE, false);
      return;
     }

   // BtnPrev は削除済み。ここには何も残さない

   if(sparam == "CCOMP_Scan_BtnBB")
     {
      Print("BtnBB clicked: g_bbOn=", !g_bbOn);
      g_bbOn = !g_bbOn;
      GlobalVariableSet("CCOMP_UI_BB", g_bbOn ? 1.0 : 0.0);
      if(!g_bbOn)
         ObjectsDeleteAll(0, "CCOMP_BB_");
      UpdateAndDraw();
      ObjectSetInteger(0, sparam, OBJPROP_STATE, false);
      return;
     }

   if(sparam == "CCOMP_Scan_BtnPivot")
     {
      g_pivotOn = !g_pivotOn;
      GlobalVariableSet("CCOMP_UI_PIVOT", g_pivotOn ? 1.0 : 0.0);
      g_pivotBarTime = 0; // ★ キャッシュを消して、押した瞬間に再計算
      g_pivotCacheSymbol = "";
      UpdateAndDraw();
      ObjectSetInteger(0, sparam, OBJPROP_STATE, false);
      return;
     }

   if(sparam == "CCOMP_Scan_BtnLog")
     {
      g_logOn = !g_logOn;
      GlobalVariableSet("CCOMP_UI_LOG", g_logOn ? 1.0 : 0.0);
      SLG_SetOn(g_logOn);
      DrawStatsPanel();
      ChartRedraw(0);
      return;
     }
   if(sparam == "CCOMP_Scan_BtnStats")
     {
      g_statsOn = !g_statsOn;
      GlobalVariableSet("CCOMP_UI_STATS", g_statsOn ? 1.0 : 0.0);
      DrawStatsPanel();
      ChartRedraw(0);
      return;
     }
   if(sparam == "CCOMP_Scan_BtnReport")
     {
      bool ok = SLG_WriteUnified();
      if(ok)
         Alert("検証レポートを出力しました: MQL5\\Files\\" + SLG_ReportPath());
      else
         Alert("検証レポートを出力できませんでした(検証ログが初期化されていない、または書き込めません)");
      return;
     }

   string wickPrefix = "CCOMP_Wick_Row_";
   if(StringFind(sparam, wickPrefix) == 0)
     {
      string idxStr = StringSubstr(sparam, StringLen(wickPrefix));
      int r = (int)StringToInteger(idxStr);

      if(r >= 0 && r < g_wickHistoryCount)
        {
         string sym = g_wickHistory[r].symbol;
         ENUM_TIMEFRAMES tf = g_wickHistory[r].tf;

         if(OpenInNewChart)
            ChartOpen(sym, tf);
         else
            ChartSetSymbolPeriod(0, sym, tf);
        }
      return;
     }

   string prefix = "CCOMP_Scan_Row_";
   if(StringFind(sparam, prefix) != 0) return;

   string idxStr = StringSubstr(sparam, StringLen(prefix));
   int r = (int)StringToInteger(idxStr);

   if(r < 0 || r >= g_rowCount) return;

   string sym = g_rowSymbol[r];
   ENUM_TIMEFRAMES tf = g_rowTF[r];

   if(OpenInNewChart)
     {
      long newChartId = ChartOpen(sym, tf);
      if(newChartId == 0) Print("チャートを開けませんでした: ", sym);
     }
   else
     {
      bool ok = ChartSetSymbolPeriod(0, sym, tf);
      if(!ok) Print("通貨ペア/時間足の切り替えに失敗しました: ", sym, " ", EnumToString(tf));
     }
  }

string GetATRExplanation(const int score)
  {
   if(score >= 2) return("1本の値動き：かなり小さい");
   if(score == 1) return("1本の値動き：やや小さい");
   return("1本の値動き：通常～大きめ");
  }

string GetBBExplanation(const int score)
  {
   if(score >= 2) return("価格の広がり：かなり狭い");
   if(score == 1) return("価格の広がり：やや狭い");
   return("価格の広がり：通常～大きい");
  }

string GetRangeExplanation(const int score)
  {
   if(score >= 2) return("20期間の活動範囲：かなり狭い");
   if(score == 1) return("20期間の活動範囲：やや狭い");
   return("20期間の活動範囲：通常～大きい");
  }

string GetADXExplanation(const int score)
  {
   if(score >= 2) return("トレンド強度：弱い");
   if(score == 1) return("トレンド強度：やや弱い");
   return("トレンド強度：強め");
  }

string GetStateExplanation(const CCOMP_STATE st)
  {
   switch(st)
     {
      case CCOMP_NORMAL:             return("通常の値動きです。圧縮は見られません");
      case CCOMP_COMPRESSION:        return("値動きが縮み始めています（弱い圧縮）");
      case CCOMP_STRONG_COMPRESSION: return("値動きがかなり縮んでいます（強い圧縮）");
      case CCOMP_TIGHT_COMPRESSION:  return("値動きが極めて縮んでいます（非常に強い圧縮）");
      case CCOMP_TRANSITION:         return("強い圧縮から値幅が広がり始めました（方向は不明）");
     }
   return("");
  }

string GetDeltaExplanation(const int delta)
  {
   if(delta > 0) return("前回よりScoreが上がり、圧縮が強まっています");
   if(delta < 0) return("前回よりScoreが下がり、圧縮が弱まっています");
   return("前回からScoreの変化はありません");
  }

int g_detailLineCount = 0;

void SetDetailLine(const int j, const int total, const string text, const color clr)
  {
   string name = "CCOMP_Scan_Detail_" + IntegerToString(j);
   bool lower = (DetailCorner == CORNER_LEFT_LOWER  || DetailCorner == CORNER_RIGHT_LOWER);
   bool right = (DetailCorner == CORNER_RIGHT_UPPER || DetailCorner == CORNER_RIGHT_LOWER);

   if(ObjectFind(0, name) < 0)
     {
      ObjectCreate(0, name, OBJ_LABEL, 0, 0, 0);
      ObjectSetInteger(0, name, OBJPROP_FONTSIZE, 9);
      ObjectSetString(0, name, OBJPROP_FONT, "MS Gothic");
      ObjectSetInteger(0, name, OBJPROP_SELECTABLE, false);
      ObjectSetInteger(0, name, OBJPROP_BACK, false);
     }

   ENUM_ANCHOR_POINT anchor;
   if(lower) anchor = right ? ANCHOR_RIGHT_LOWER : ANCHOR_LEFT_LOWER;
   else      anchor = right ? ANCHOR_RIGHT_UPPER : ANCHOR_LEFT_UPPER;

   int lineH = 14;
   int y = lower ? DetailY + (total - 1 - j) * lineH : DetailY + j * lineH;

   ObjectSetInteger(0, name, OBJPROP_CORNER, DetailCorner);
   ObjectSetInteger(0, name, OBJPROP_ANCHOR, anchor);
   ObjectSetInteger(0, name, OBJPROP_XDISTANCE, DetailX);
   ObjectSetInteger(0, name, OBJPROP_YDISTANCE, y);
   ObjectSetString(0, name, OBJPROP_TEXT, text);
   ObjectSetInteger(0, name, OBJPROP_COLOR, clr);
  }

// 底スコアC：AIとは、別。反転の、形の、点数
int BottomScoreCalc(const int idx, string &reason)
  {
   int score = 0;
   reason = "";

   CCOMP_STATE st = DisplayStateForRow(idx);
   if(st == CCOMP_STRONG_COMPRESSION || st == CCOMP_TIGHT_COMPRESSION || st == CCOMP_TRANSITION)
     {
      score += 20;
      reason += "圧縮 ";
     }

   if(TDS_Enable && g_td[idx].ready && g_td[idx].recent)
     {
      score += 20;
      reason += "TD完了 ";
     }

   if(WLF_Enable && g_wlf[idx].ready && g_wlf[idx].found && g_wlf[idx].state == 2)
     {
      score += 20;
      reason += "ウォルフP5 ";
     }

   if(HARM_Enable && g_harm[idx].ready && g_harm[idx].found)
     {
      score += 15;
      reason += "ハーモニック ";
     }

   if(RSI_Enable && g_rsi[idx].ready && g_rsi[idx].divDir != 0)
     {
      score += 15;
      reason += "RSIダイバ ";
     }

   if(g_st[idx].ready && g_st[idx].flipped)
     {
      score += 10;
      reason += "ST反転 ";
     }

   // D：H4の、位置を、足す
   // 強いレンジ = H4 200EMA付近で、横ばい = 反転の形が、生きやすい
   // トレンド = +0。形の点数を、引かない
   {
    int siH4 = idx / g_tfCount;
    if(siH4 >= 0 && siH4 < ArraySize(g_h4RangeState))
      {
       int h4State = g_h4RangeState[siH4];
       if(h4State == 2)
         {
          score += 15;
          reason += "H4強レンジ ";
         }
       else if(h4State == 1)
         {
          score += 10;
          reason += "H4レンジ注意 ";
         }
      }
   }
   // D-2：通貨強さの、差を、足す
   // 差が、小さい = 横ばいっぽい = 反転の形が、生きやすい
   // 差が、大きい = +0。形の点数を、引かない
   {
    string symB = g_scan[idx].symbol;
    if(StringLen(symB) == 6 && g_strength.IsReady())
      {
       string baseB = StringSubstr(symB, 0, 3);
       string quoteB = StringSubstr(symB, 3, 3);
       double diffB = MathAbs(g_strength.GetScoreByCurrency(baseB) - g_strength.GetScoreByCurrency(quoteB));
       if(diffB <= 15.0)
         {
          score += 10;
          reason += "強さ差小 ";
         }
       else if(diffB <= 30.0)
         {
          score += 5;
          reason += "強さ差中 ";
         }
      }
   }   
   
      // BB/Pivot ボーナス：反転スコアだけに足す。圧縮スコアには足さない
   // 近い = 価格と線の距離が 0.5 ATR以下
   {
    double atrB = 0.0;
    double atrBufB[1];
    if(CopyBuffer(g_scan[idx].atrHandle, 0, 1, 1, atrBufB) == 1)
       atrB = atrBufB[0];
    double pxB = iClose(g_scan[idx].symbol, g_scan[idx].tf, 1);
    if(atrB > 0.0 && pxB > 0.0)
      {
       int bonusB = 0;
       bool nearPivot = false;
       bool nearBB200 = false;
       bool nearBB20 = false;

       // Pivot：前日 P / 週足 P のどちらかに近い
       double piv = 0.0;
       double ph = iHigh(g_scan[idx].symbol, PERIOD_D1, 1);
       double pl = iLow(g_scan[idx].symbol, PERIOD_D1, 1);
       double pc = iClose(g_scan[idx].symbol, PERIOD_D1, 1);
       if(ph > 0.0 && pl > 0.0 && pc > 0.0)
          piv = (ph + pl + pc) / 3.0;
       if(piv > 0.0 && MathAbs(pxB - piv) <= 0.5 * atrB)
          nearPivot = true;

       // 週足Pivotと日足Pivotが重なったら、1回分だけ数える。あとで +5
       bool overlapB = false;
       double wHigh = iHigh(g_scan[idx].symbol, PERIOD_W1, 1);
       double wLow = iLow(g_scan[idx].symbol, PERIOD_W1, 1);
       double wClose = iClose(g_scan[idx].symbol, PERIOD_W1, 1);
       if(wHigh > 0.0 && wLow > 0.0 && wClose > 0.0 && piv > 0.0)
         {
          double wpiv = (wHigh + wLow + wClose) / 3.0;
          if(MathAbs(wpiv - piv) <= 0.5 * atrB && MathAbs(pxB - wpiv) <= 0.5 * atrB)
             overlapB = true;
         }

       // BB200：今の時間足の200SMA
       int hBB200 = iMA(g_scan[idx].symbol, g_scan[idx].tf, 200, 0, MODE_SMA, PRICE_CLOSE);
       if(hBB200 != INVALID_HANDLE)
         {
          double bBuf[1];
          if(CopyBuffer(hBB200, 0, 1, 1, bBuf) == 1 && bBuf[0] > 0.0)
             if(MathAbs(pxB - bBuf[0]) <= 0.5 * atrB)
                nearBB200 = true;
          IndicatorRelease(hBB200);
         }
       // BB20：BB200と両方近いときは、BB200を優先。BB20だけのときだけ +5
       int hBB20 = iMA(g_scan[idx].symbol, g_scan[idx].tf, 20, 0, MODE_SMA, PRICE_CLOSE);
       if(hBB20 != INVALID_HANDLE)
         {
          double bBuf20[1];
          if(CopyBuffer(hBB20, 0, 1, 1, bBuf20) == 1 && bBuf20[0] > 0.0)
             if(MathAbs(pxB - bBuf20[0]) <= 0.5 * atrB)
                nearBB20 = true;
          IndicatorRelease(hBB20);
         }

       // 髭：直近の確定足に、髭がある
       bool hasWickB = false;
       WICK_Info wB;
       if(WICK_Check(g_scan[idx].symbol, g_scan[idx].tf, 1, WickRangeMult, WickMinRatio, wB))
          hasWickB = true;

       if(nearPivot) bonusB += 10;
       if(nearBB200) bonusB += 10;
       else if(nearBB20) bonusB += 5;
       if(nearPivot && nearBB200) bonusB += 5; // 両方近い
       if(overlapB) bonusB += 5; // 週+日が重なる
       if(hasWickB) bonusB += 5; // 髭あり
       if(bonusB > 30) bonusB = 30; // 上限 +30

       if(bonusB > 0)
         {
          score += bonusB;
          reason += StringFormat("BB/Pivot+%d ", bonusB);
         }
      }
   }
   
   if(score > 100) score = 100;
   if(StringLen(reason) == 0) reason = "反転の形なし";
   return score;
  }

void DrawDetailPanel()  
    {
   if(!ShowDetailPanel)
     {
      ObjectsDeleteAll(0, "CCOMP_Scan_Detail_");
      g_detailLineCount = 0;
      return;
     }

   string lines[80];
   color  clrs[80];
   int    L = 0;
   
   bool isClean = (g_filterMode == 6);

   ENUM_TIMEFRAMES curTF = (ENUM_TIMEFRAMES)_Period;
   string tfName = EnumToString(curTF);
   StringReplace(tfName, "PERIOD_", "");

   int idx = -1;
   for(int i = 0; i < g_scanTotal; i++)
      if(g_scan[i].symbol == _Symbol && g_scan[i].tf == curTF) { idx = i; break; }

   if(idx < 0)
     {
      lines[L] = StringFormat("【解説】%s %s は監視対象外です（時間足の選択ONを確認してください）", _Symbol, tfName);
      clrs[L]  = clrWheat; L++;
     }
        if(idx < 0)
     {
      for(int j = 0; j < L; j++)
         SetDetailLine(j, L, lines[j], clrs[j]);

      for(int j = L; j < g_detailLineCount; j++)
         ObjectDelete(0, "CCOMP_Scan_Detail_" + IntegerToString(j));
      g_detailLineCount = L;
      return;
     }
     
   else if(!g_scan[idx].ready)
     {
      lines[L] = StringFormat("【解説】%s %s 計算中...", _Symbol, tfName);
      clrs[L]  = clrWheat; L++;
     }
   else
     {
      CCOMP_Instance inst = g_scan[idx];
      color base = clrWhite;

      // 冒頭1行目：H4タグを先頭に付けて、1行全体をタグの色にする
      // 一覧と同じ g_h4RangeState / g_h4RangeDir を使うので、判定はズレない
      {
         int siRangeTop = (idx >= 0 ? idx / g_tfCount : -1);
         string h4TagTop = "";
         color  h4ClrTop = clrWhite;
         if(siRangeTop >= 0 && siRangeTop < g_symbolCount)
           {
            int rangeStateTop = g_h4RangeState[siRangeTop];
            int rangeDirTop = g_h4RangeDir[siRangeTop];
            if(rangeStateTop == 2)
              {
               h4TagTop = "[H4強レンジ] ";
               h4ClrTop = clrYellow;
              }
            else if(rangeStateTop == 1)
              {
               h4TagTop = "[H4レンジ注意] ";
               h4ClrTop = clrWheat;
              }
            else
              {
               if(rangeDirTop > 0)
                 {
                  h4TagTop = "[H4トレンド▲] ";
                  h4ClrTop = clrDodgerBlue;
                 }
               else if(rangeDirTop < 0)
                 {
                  h4TagTop = "[H4トレンド▼] ";
                  h4ClrTop = clrRed;
                 }
               else
                 {
                  h4TagTop = "[H4トレンド■] ";
                  h4ClrTop = clrWhite;
                 }
              }
           }

         lines[L] = h4TagTop + StringFormat("【解説】%s %s   状態: %s   Score %d/8",
                                 inst.symbol, tfName, CCOMP_StateText(inst.state), inst.score);
         clrs[L]  = h4ClrTop; L++;
      }

   // すっきり：ここで終わり。タイトル + AI + 反転スコアだけ
   if(isClean)
     {
      if(AI_Enable)
        {
         AI_Prediction aiPred;
         if(AI_GetCurrentPrediction(aiPred))
           {
            lines[L] = StringFormat("  AI %s %.0f%%", AI_DirMark(aiPred.direction), aiPred.confidence);
            clrs[L]  = (aiPred.confidence >= AI_HighConfidence) ? (aiPred.direction > 0 ? clrDodgerBlue : (aiPred.direction < 0 ? clrHotPink : clrWhite)) : clrWhite;
            L++;
           }
        }
      string bottomReasonC = "";
      int bottomScoreC = BottomScoreCalc(idx, bottomReasonC);
      lines[L] = StringFormat("  [反転スコア] %d/100  %s", bottomScoreC, bottomReasonC);
      clrs[L] = (bottomScoreC >= 70 ? clrAqua : (bottomScoreC >= 50 ? clrYellow : clrWhite));
      L++;

      for(int j = 0; j < L; j++)
         SetDetailLine(j, L, lines[j], clrs[j]);
      for(int j = L; j < g_detailLineCount; j++)
         ObjectDelete(0, "CCOMP_Scan_Detail_" + IntegerToString(j));
      g_detailLineCount = L;
      return;
     }

   if(!isClean)

   if(!isClean)
     {
      lines[L] = "  " + GetStateExplanation(inst.state);
      clrs[L]  = base; L++;

      lines[L] = StringFormat("  ATR    %d/2  %s  (ATR%% %.3f / 過去%d本中 下位%.0f%%)",
                              inst.atrScore, GetATRExplanation(inst.atrScore),
                              inst.atrPct, inst.lookback, inst.atrPctile);
      clrs[L]  = base; L++;

      lines[L] = StringFormat("  BB幅   %d/2  %s  (BB幅%% %.3f / 過去%d本中 下位%.0f%%)",
                              inst.bbScore, GetBBExplanation(inst.bbScore),
                              inst.bbWidthPct, inst.lookback, inst.bbPctile);
      clrs[L]  = base; L++;

      lines[L] = StringFormat("  Range  %d/2  %s  (Range%% %.3f / 過去%d本中 下位%.0f%%)",
                              inst.rangeScore, GetRangeExplanation(inst.rangeScore),
                              inst.range20Pct, inst.lookback, inst.rangePctile);
      clrs[L]  = base; L++;

      lines[L] = StringFormat("  ADX    %d/2  %s  (ADX %.1f)",
                              inst.adxScore, GetADXExplanation(inst.adxScore), inst.adxValue);
      clrs[L]  = base; L++;
      }

   if(!isClean)
     {
      lines[L] = StringFormat("  Delta %+d : %s", inst.delta, GetDeltaExplanation(inst.delta));
      clrs[L]  = base; L++;

      lines[L] = StringFormat("  Age %d : 同じ状態が%d本続いています（%s足の確定足ベース）",
                              inst.age, inst.age, tfName);
      clrs[L]  = base; L++;

      {
         double tot = OutcomeStatGet(idx, 0);
         double up = OutcomeStatGet(idx, 1);
         double dn = OutcomeStatGet(idx, 2);
         double fl = OutcomeStatGet(idx, 3);
         double nm = OutcomeStatGet(idx, 4);
         double nd = OutcomeStatGet(idx, 5);
         double ud = OutcomeStatGet(idx, 6);
         lines[L] = StringFormat("  [過去TRANSITION] 完了%.0f件 上%.0f 下%.0f だまし%.0f 不発%.0f 方向なし%.0f 未確定%.0f ブレイク率%.1f%%",
                                 tot, up, dn, fl, nm, nd, ud,
                                 (tot > 0.0 ? (up + dn) / tot * 100.0 : 0.0));
         clrs[L] = base; L++;

         // STEP 4-4：発射の、順番の、中身
         if(inst.state == CCOMP_TRANSITION || DisplayStateForRow(idx) == CCOMP_TRANSITION)
           {
            double base4 = 0.0, sess4 = 0.0, h4_4 = 0.0;
            TransitionRankingScore_STEP4_Detail(idx, base4, sess4, h4_4);
            lines[L] = StringFormat("  [STEP4順位] 合計%.1f = 実績込み%.1f + 時間帯%+.0f + H4%+.0f",
                                    base4 + sess4 + h4_4, base4, sess4, h4_4);
            clrs[L] = clrWheat; L++;
           }
         if(StringLen(g_lastOutcome[idx]) > 0)
           {
            lines[L] = "  [前回結果] " + g_lastOutcome[idx];
            clrs[L] = CCOMP_StateColor(DisplayStateForRow(idx));
            L++;
           }
      if(!isClean)
        { 
         for(int sc = 0; sc <= 8; sc++)
           {
            double n = OutcomeStatGet(idx, 0, sc);
            if(n <= 0.0) continue;
            lines[L] = StringFormat("    開始Score %d: %.0f件 / 上%.0f 下%.0f だまし%.0f",
                                    sc, n, OutcomeStatGet(idx, 1, sc),
                                    OutcomeStatGet(idx, 2, sc), OutcomeStatGet(idx, 3, sc));
            clrs[L] = base; L++;
           }
      }
     }
   REL_Result rrD;
   EVT_Info   evD;
   ComputeRowImminence(idx, rrD, evD);
   
   if(!isClean)
     {
      lines[L] = StringFormat("  補助: KC圧縮(BB幅がKeltner内)=%s  NR%d(直近%d本中で最小レンジ)=%s",
                              inst.kcSqueeze ? "はい" : "いいえ", CCOMP_NR_Period, CCOMP_NR_Period,
                              inst.isNR ? "はい" : "いいえ");
      clrs[L]  = base; L++;

      // 詳細パネルに出来高情報を表示
      if(g_vol[idx].ready)
        {
         lines[L] = StringFormat("  出来高: %s %.2f (平均%.0f) / Vol↑=多い / Vol↓=少ない / Vol→=普通",
                                 g_vol[idx].state > 0 ? "Vol↑" :
                                 g_vol[idx].state < 0 ? "Vol↓" : "Vol→",
                                 g_vol[idx].ratio, g_vol[idx].volAvg);                        
         clrs[L]  = base; L++;
        }

      // 詳細パネルにTTM Squeeze情報を表示 (追加)
      if(g_ttm[idx].ready)
        {
         lines[L] = StringFormat("  TTM: %s Mom%s %.5f / SQZ中=圧縮中 / SQZ解除=動き出した",
                                 g_ttm[idx].squeeze ? "SQZ中" :
                                 g_ttm[idx].released ? "SQZ解除" : "SQZなし",
                                 g_ttm[idx].momDir > 0 ? "↑" : (g_ttm[idx].momDir < 0 ? "↓" : "→"),
                                 g_ttm[idx].momentum);                        
         clrs[L]  = base; L++;
        }

      // RSIダイバージェンス（追加）
      if(RSI_Enable && g_rsi[idx].ready)
        {
         string rsiDivText = "";
         if(g_rsi[idx].divDir > 0)      rsiDivText = "買いダイバージェンス（RSI上昇 / 価格下落）";
         else if(g_rsi[idx].divDir < 0) rsiDivText = "売りダイバージェンス（RSI下落 / 価格上昇）";
         else                           rsiDivText = "ダイバージェンスなし";

         lines[L] = StringFormat("  [RSI] %.1f %s / 価格とRSIの向きが逆=反転の兆し", g_rsi[idx].rsiNow, rsiDivText);
         clrs[L]  = (g_rsi[idx].divDir != 0) ? clrAqua : clrWhite; L++;
        }

      // Supertrend（追加）
      if(g_st[idx].ready)
        {
         lines[L] = StringFormat("  ST: %s %.5f (%d本継続%s) / 価格が線より上=上昇 / 下=下降",
                                 g_st[idx].dir > 0 ? "上昇" : "下降",
                                 g_st[idx].line,
                                 g_st[idx].trendBars,
                                 g_st[idx].flipped ? " / 反転" : "");                                 
         clrs[L]  = (g_st[idx].dir > 0) ? clrDodgerBlue : clrHotPink; L++;
        }

      // Donchian（追加）
      if(g_don[idx].ready)
        {
         lines[L] = StringFormat("  DON: %s (上%.5f / 下%.5f) / 上=高値を抜けた / 下=安値を抜けた",
                                 g_don[idx].dir > 0 ? "上ブレイク" :
                                 g_don[idx].dir < 0 ? "下ブレイク" : "レンジ内",
                                 g_don[idx].upper, g_don[idx].lower);                                 
         clrs[L]  = (g_don[idx].dir > 0) ? clrDodgerBlue : (g_don[idx].dir < 0 ? clrHotPink : clrWhite); L++;
        }

      // Supertrend（追加）のブロックの終わり

      if(REL_Enable)
        {
         lines[L] = StringFormat("  予兆スコア %.0f%%%s  (自身の圧縮%.0f%% / 関連の圧縮%.0f%% / 関連の急変%.0f%% / 指標・開場%.0f%%)  ※目安であり確率ではありません",
                                 rrD.pct, rrD.dir > 0 ? " 方向目安↑" : (rrD.dir < 0 ? " 方向目安↓" : ""),
                                 rrD.compSelf * 100.0, rrD.compRel * 100.0, rrD.spikeRel * 100.0, rrD.event * 100.0);
         clrs[L]  = CCOMP_StateColor(inst.state); L++;

         lines[L] = StringFormat("  関連ペア(|相関|%.1f以上): %d本   急変中: %s   強く圧縮中: %s",
                                 REL_MinCorr, rrD.nRelated,
                                 StringLen(rrD.topSpike) > 0 ? rrD.topSpike : "なし",
                                 StringLen(rrD.topComp)  > 0 ? rrD.topComp  : "なし");
         clrs[L]  = base; L++;
        

      // EMA v2.0: 解説パネルに詳細なアライメント情報を表示
      if(InpEMAAlignEnable)
        {
         int siD = -1;
         for(int s = 0; s < g_symbolCount; s++)
            if(g_symbols[s] == inst.symbol) { siD = s; break; }
         if(siD >= 0 && g_emaAlign[siD].ready)
           {
            EMA_ALIGN_Result ea = g_emaAlign[siD];

            string h4Txt = !InpEMAAlignUseH4 ? "判定外" : (ea.slopeH4 > 0 ? "上向き" : (ea.slopeH4 < 0 ? "下向き" : "横ばい"));
            string h1Txt = (ea.slopeH1 > 0 ? "上向き" : (ea.slopeH1 < 0 ? "下向き" : "横ばい"));
            string posTxt = (ea.pricePos > 0 ? "H1 EMAより上" : (ea.pricePos < 0 ? "H1 EMAより下" : "H1 EMA付近"));
            string alignTxt = (ea.dir > 0 ? " → 押し目条件成立" : (ea.dir < 0 ? " → 戻り条件成立" : " → 条件なし"));
            lines[L] = StringFormat("  [EMAアライメント v2.0] H4 %s / H1 %s / 価格は%s%s",
                                    h4Txt, h1Txt, posTxt, alignTxt);
            clrs[L] = (ea.dir != 0 ? clrAqua : clrWheat); L++;

            if(ea.dir != 0)
              {
               string divTxt = "";
               if(ea.divergence > 0) divTxt = " ダイバージェンス(買い)↗";
               else if(ea.divergence < 0) divTxt = " ダイバージェンス(売り)↘";

               lines[L] = StringFormat("    トレンド強度:%d/100 | 深さスコア:%d/100 | アライメント:%d/100 | EQS:%d/100%s",
                                       ea.trendStrength, ea.depthScore, ea.alignmentScore, ea.eqs, divTxt);
               clrs[L] = (ea.eqs >= 70 ? clrAqua : (ea.eqs >= 40 ? clrYellow : base)); L++;

               lines[L] = StringFormat("    ゾーン:%s | 動的ATR倍率:%.2f | H4 ATR:%.5f | 距離:%.5f",
                                       ea.zoneLabel, ea.dynamicATRMult, ea.atrH4, ea.distH4);
               clrs[L] = base; L++;
              }

            if(InpEMAAlignUseD1)
              {
               string d1Txt = (ea.slopeD1 > 0 ? "上向き" : (ea.slopeD1 < 0 ? "下向き" : "横ばい"));
               bool d1Filter = (ea.slopeD1 != 0 && ea.slopeD1 != (InpEMAAlignUseH4 ? ea.slopeH4 : ea.slopeH1));
               lines[L] = StringFormat("    [EMA200 日足] %s%s", d1Txt,
                                       d1Filter ? " → トレンド方向不一致でフィルタ適用中" : "");
               clrs[L] = d1Filter ? clrAqua : base; L++;
              }

            if(InpEMAAlignUseM15)
              {
               string m15Txt = (ea.slopeM15 > 0 ? "上向き" : (ea.slopeM15 < 0 ? "下向き" : "横ばい"));
               string m15Pos = (ea.pricePosM15 > 0 ? "M15 EMAより上" : (ea.pricePosM15 < 0 ? "M15 EMAより下" : "M15 EMA近"));
               lines[L] = StringFormat("    [EMA200 M15] %s / 価格は%s", m15Txt, m15Pos);
               clrs[L]  = base; L++;
              }

            if(InpEMAAlignUseH4)
              {
               string h4MedTxt = (ea.slopeH4Med > 0 ? "上向き" : (ea.slopeH4Med < 0 ? "下向き" : "横ばい"));
               string h4LongTxt = (ea.slopeH4Long > 0 ? "上向き" : (ea.slopeH4Long < 0 ? "下向き" : "横ばい"));
               bool trendAlign = (ea.slopeH4 == ea.slopeH4Med && ea.slopeH4 == ea.slopeH4Long && ea.slopeH4 != 0);
               lines[L] = StringFormat("    [H4トレンド確認] 短期:%s / 中期:%s / 長期:%s%s",
                                       h4Txt, h4MedTxt, h4LongTxt,
                                       trendAlign ? " → 3期間揃い(強トレンド)" : "");
               clrs[L] = trendAlign ? clrAqua : base; L++;
              }

            // 詳細パネル：もう計算済みの g_emaAlign[siD] から押し目買い % / 戻り売り % を1行で出す
            {
             double pushD = 50.0, pullD = 50.0;
             if(EMA_PullbackPctFromAlign(ea, pushD, pullD))
                lines[L] = StringFormat("    押し目買い %.0f%% / 戻り売り %.0f%%", pushD, pullD);
             else
                lines[L] = "    押し目買い - / 戻り売り -（計算未完了）";
             clrs[L] = clrYellow; L++;
            }
           }
         else
           {
            lines[L] = "    押し目買い - / 戻り売り -（計算未完了）";
            clrs[L] = base; L++;
           }
        }

      // 一覧の短い表記の解説：押し戻し / EQS / 連鎖
      {
       int cascadeD = CascadeCount(inst.symbol);
       if(cascadeD >= 2)
          lines[L] = StringFormat("  [連鎖] %d足で圧縮中：同じ通貨で、%d個の時間足が、同時に圧縮しています", cascadeD, cascadeD);
       else
          lines[L] = "  [連鎖] なし：この通貨で、圧縮しているのは、この時間足だけです";
       clrs[L] = base; L++;

       int siED = -1;
       for(int s = 0; s < g_symbolCount; s++)
          if(g_symbols[s] == inst.symbol) { siED = s; break; }
       if(siED >= 0 && g_emaAlign[siED].ready)
          lines[L] = StringFormat("  [EQS] %d/100：エントリーの形の点数です。確率ではありません。高いほど、トレンド・深さ・揃い方が、きれいです", g_emaAlign[siED].eqs);
       else
          lines[L] = "  [EQS] -：EMAの計算が、まだ、終わってません";
       clrs[L] = base; L++;

       double pushD2 = 50.0, pullD2 = 50.0;
       if(siED >= 0 && siED < g_symbolCount && EMA_PullbackPctFromAlign(g_emaAlign[siED], pushD2, pullD2))
          lines[L] = StringFormat("  [押し戻し] 一覧の（押%.0f/%.0f）は、押し目買い %.0f%% / 戻り売り %.0f%% の、短い書き方です", pushD2, pullD2, pushD2, pullD2);
       else
          lines[L] = "  [押し戻し] 一覧の（押し-戻し-）は、まだ、計算できてません";
       clrs[L] = base; L++;
      }
      }
      }

      string evNext = (evD.minToNext >= 0)
         ? StringFormat("%s %s(重要度%d) %d分後", evD.nextCur, evD.nextName, evD.nextImp, evD.minToNext)
         : (EVT_UseCalendar ? (g_evtOk ? "なし" : "カレンダー" + EVT_StatusText()) : "(無効)");
      string evLast = (evD.minSinceLast >= 0)
         ? StringFormat("%s %s %d分前", evD.lastCur, evD.lastName, evD.minSinceLast) : "なし";
      lines[L] = StringFormat("  次の指標: %s   直前の指標: %s", evNext, evLast);
      clrs[L]  = base; L++;

      if(EVT_UseSessions)
        {
         lines[L] = (evD.minToSession >= 0)
            ? StringFormat("  次の市場開場: %s %d分後", evD.sessionName, evD.minToSession)
            : "  次の市場開場: なし";
         clrs[L]  = base; L++;
        }
    
      if(!isClean)
        {
      if(TDS_Enable && g_td[idx].ready)
        {
         TDS_Result td = g_td[idx];
         string tdDir = "";
         string tdDirText = "";
         if(td.recentDir > 0)      { tdDir = "↑"; tdDirText = "売りシグナル点灯中"; }
         else if(td.recentDir < 0) { tdDir = "↓"; tdDirText = "買いシグナル点灯中"; }
         else                      { tdDir = "-"; tdDirText = "シグナルなし"; }

         string setupTxt = (td.setupCount > 0) ? StringFormat("%s%d/9", TDS_DirChar(td.setupDir), td.setupCount) : "なし";
         string cdTxt    = (td.cdCount > 0)    ? StringFormat("%s%d/13", TDS_DirChar(td.cdDir), td.cdCount) : "なし";
         string done = "";
         if(td.lastSetupAgo >= 0)
            done += StringFormat("%s9%s %d本前", TDS_DirChar(td.lastSetupDir), td.lastPerfect ? "(パーフェクト)" : "", td.lastSetupAgo);
         if(td.lastCdAgo >= 0)
           {
            if(StringLen(done) > 0) done += " / ";
            done += StringFormat("%s13 %d本前", TDS_DirChar(td.lastCdDir), td.lastCdAgo);
           }
         if(StringLen(done) == 0) done = "なし";

         lines[L] = StringFormat("  [TD %s]: %s (セットアップ%s, カウントダウン%s)", tdDir, tdDirText, setupTxt, cdTxt);
         clrs[L]  = CCOMP_StateColor(inst.state); L++;

         lines[L] = StringFormat("  ・直近の完了：%s", done);
         clrs[L]  = clrWhite; L++;

         if(inst.state == CCOMP_TRANSITION && td.recent)
           {
            lines[L] = "  判定：圧縮解除とTDのトレンド疲弊シグナルが一致。反転の信頼度が高い状態です。";
            clrs[L]  = clrAqua; L++;
           }
         else
           {
            lines[L] = "  判定：トレンドの疲弊を示唆。押し目買い/戻り売りのタイミングを窺っています。";
            clrs[L]  = clrWhite; L++;
           }
        }

      if(WLF_Enable && g_wlf[idx].ready)
        {
         WLF_Result w = g_wlf[idx];
         string wlfDir = "";
         string wlfDirText = "";
         if(w.dir > 0)      { wlfDir = "↑"; wlfDirText = "買いシグナル"; }
         else if(w.dir < 0) { wlfDir = "↓"; wlfDirText = "売りシグナル"; }
         else               { wlfDir = "-"; wlfDirText = "シグナルなし"; }

         if(!w.found)
           {
            lines[L] = StringFormat("  [Wolfe波動 %s]: %s (直近でポイント5まで揃ったパターンはありません)", wlfDir, wlfDirText);
            clrs[L]  = clrWhite; L++;
           }
         else
           {
            bool tdAl = (TDS_Enable && g_td[idx].ready && g_td[idx].recent && g_td[idx].recentDir == -w.dir);
            bool rev  = (w.pinBar || w.engulf);
            string stateTxt = (w.state == 2) ? "ポイント5確定" : "ポイント5候補";

            lines[L] = StringFormat("  [Wolfe波動 %s]: %s (%s)", wlfDir, wlfDirText, stateTxt);
            clrs[L]  = CCOMP_StateColor(inst.state); L++;

            lines[L] = StringFormat("  ・ターゲット(EPA): %s (RR %.1f)  ・反転足: %s",
                                    DoubleToString(w.epa, w.digits), w.rr,
                                    (rev ? (w.pinBar ? "ピンバーあり" : "包み足あり") : "なし"));
            clrs[L]  = clrWhite; L++;

            string judge = "";
            if(w.state != 2)
               judge = "ポイント5候補です。終値が1-3ラインの内側へ戻って足が確定するのを待ちます。";
            else if(tdAl && rev)
               judge = "ウォルフP5確定 + TD完了 + 反転足 → 3条件が揃った強力なシグナルです。";
            else if(tdAl)
               judge = "ウォルフP5確定 + TD完了。反転足の確認を待ってエントリー検討。";
            else
               judge = "ウォルフP5確定のみ。ターゲットへの上昇/下落を期待します。";
            lines[L] = StringFormat("  判定：%s", judge);
            clrs[L]  = (w.state == 2 && tdAl) ? clrAqua : clrWhite; L++;
           }
        }

      if(ICH_Enable && g_ich[idx].ready)
        {
         ICH_Result ic = g_ich[idx];
         string ichDir = "";
         string ichDirText = "";
         if(ic.relDir > 0)      { ichDir = "↑"; ichDirText = "買い優位"; }
         else if(ic.relDir < 0) { ichDir = "↓"; ichDirText = "売り優位"; }
         else                   { ichDir = "-"; ichDirText = "方向感なし"; }

         string posTxt = (ic.pos > 0) ? "雲の上" : ((ic.pos < 0) ? "雲の下" : "雲の中");
         int roles = (ic.relDir > 0 ? ic.bullRoles : ic.bearRoles);
         string trendDir = (ic.relDir > 0 ? "買い" : "売り");

         lines[L] = StringFormat("  [一目均衡表 %s]: %s (三役のうち%dつが%s方向)",
                                 ichDir, ichDirText, roles, trendDir);
         clrs[L]  = CCOMP_StateColor(inst.state); L++;

         lines[L] = StringFormat("  ・価格：%s  ・転換線：基準線を%sに抜けています  ・遅行スパン：%s",
                                 posTxt,
                                 (ic.relKind > 0 ? "上" : (ic.relKind < 0 ? "下" : "交差中")),
                                 (ic.chikou > 0 ? "26本前の価格より上" : (ic.chikou < 0 ? "26本前の価格より下" : "価格と同等")));
         clrs[L]  = clrWhite; L++;

         if(inst.state == CCOMP_TRANSITION && ic.relKind != 0)
           {
            lines[L] = StringFormat("  判定：圧縮解除と一目の%sサインが一致。%s方向へのブレイクアウト期待大。",
                                    trendDir, (ic.relDir > 0 ? "上" : "下"));
            clrs[L]  = clrAqua; L++;
           }
         else if(inst.state != CCOMP_NORMAL && ic.thin && ic.pos == 0)
           {
            lines[L] = "  判定：一目均衡表も圧縮を示しています（薄い雲の中に価格があるため、様子見推奨）";
            clrs[L]  = clrYellow; L++;
           }
         else
           {
            lines[L] = StringFormat("  判定：現在は%s方向を支持していますが、完全な三役揃いではないため注意深く見守ります。", trendDir);
            clrs[L]  = clrWhite; L++;
           }
        }

      if(HARM_Enable && g_harm[idx].ready)
        {
         HARM_Result hm = g_harm[idx];
         string harmDir = "";
         string harmDirText = "";
         if(hm.direction > 0)      { harmDir = "↑"; harmDirText = "買いシグナル"; }
         else if(hm.direction < 0) { harmDir = "↓"; harmDirText = "売りシグナル"; }
         else                      { harmDir = "-"; harmDirText = "シグナルなし"; }

         if(!hm.found)
           {
            lines[L] = StringFormat("  [ハーモニック %s]: %s (条件を満たすパターンは未検出)", harmDir, harmDirText);
            clrs[L]  = clrWhite; L++;
           }
         else
           {
            lines[L] = StringFormat("  [ハーモニック %s]: %s (%sパターン)", harmDir, harmDirText, hm.patternName);
            clrs[L]  = CCOMP_StateColor(inst.state); L++;

            lines[L] = StringFormat("  ・完了点(PRZ): %s  ・X=%.5f, A=%.5f, B=%.5f, C=%.5f, D=%.5f",
                                    DoubleToString(hm.PRZ, _Digits), hm.X, hm.A, hm.B, hm.C, hm.D);
            clrs[L]  = clrWhite; L++;

            string judge = "";
            if(hm.direction > 0)
               judge = "PRZ付近での買い反転を期待します。損切りはX安値の下に設定してください。";
            else
               judge = "PRZ付近での売り反転を期待します。損切りはX高値の上に設定してください。";
            lines[L] = StringFormat("  判定：%s", judge);
            clrs[L]  = clrAqua; L++;
           }
        }
        }

      if(UseSpikeOverride && TimeCurrent() < g_spikeUntil[idx])
        {
         lines[L] = StringFormat("  急変検知中: %s  ATR比%.1f Z%+.1f  （一覧では圧縮表示を解除し急変として表示）",
                                 g_spikeUp[idx] ? "上昇" : "下落", g_spikeRatio[idx], g_spikeZ[idx]);
         clrs[L]  = g_spikeUp[idx] ? SpikeUpColor : SpikeDownColor; L++;
        }
      else if(UseSpikeOverride && g_suppressed[idx])
        {
         lines[L] = "  急変により圧縮表示を解除中（圧縮がNORMALに戻るまで一覧には出ません）";
         clrs[L]  = clrWheat; L++;
        }
     }
    } // ← if(!isClean) の終わり。Delta〜急変まで

   //--- AI予測 (2行表示)
   if(AI_Enable)
     {
      AI_Prediction aiPred;
      if(AI_GetCurrentPrediction(aiPred))
        {
         lines[L] = StringFormat("  AI %s %.0f%%", AI_DirMark(aiPred.direction), aiPred.confidence);
         clrs[L]  = (aiPred.confidence >= AI_HighConfidence) ? (aiPred.direction > 0 ? clrDodgerBlue : (aiPred.direction < 0 ? clrHotPink : clrWhite)) : clrWhite;
         L++;

         lines[L] = StringFormat("  根拠: %s", aiPred.rationale);
         clrs[L]  = clrWhite;
         L++;
        }
     }

   //--- 底スコアC：AIとは、別
   if(idx >= 0)
   {
    string bottomReason = "";
    int bottomScore = BottomScoreCalc(idx, bottomReason);
    lines[L] = StringFormat("  [反転スコア] %d/100  %s", bottomScore, bottomReason);
    clrs[L] = (bottomScore >= 70 ? clrAqua : (bottomScore >= 50 ? clrYellow : clrWhite));
    L++;

    lines[L] = "  反転スコアは、確率ではありません。反転の形が、どれだけ揃ってるかの点数です"; 
    clrs[L] = clrWheat; L++;
   }
   
   if(!isClean)
     {   
    // 30.14 STEP 2-6：解説パネルに、通貨強さ 1位〜8位、全部出す
    if(g_strength.IsReady())
      {
      lines[L] = StringFormat("  [通貨強さ H1] 1位 %s %.0f / 2位 %s %.0f / 3位 %s %.0f / 4位 %s %.0f",
                              g_strength.GetCurrency(0), g_strength.GetScoreByRank(0),
                              g_strength.GetCurrency(1), g_strength.GetScoreByRank(1),
                              g_strength.GetCurrency(2), g_strength.GetScoreByRank(2),
                              g_strength.GetCurrency(3), g_strength.GetScoreByRank(3));
      clrs[L] = clrWheat; L++;

      lines[L] = StringFormat("  [通貨強さ H1] 5位 %s %.0f / 6位 %s %.0f / 7位 %s %.0f / 8位 %s %.0f",
                              g_strength.GetCurrency(4), g_strength.GetScoreByRank(4),
                              g_strength.GetCurrency(5), g_strength.GetScoreByRank(5),
                              g_strength.GetCurrency(6), g_strength.GetScoreByRank(6),
                              g_strength.GetCurrency(7), g_strength.GetScoreByRank(7));
      clrs[L] = clrWheat; L++;
      }
   
    // 30.14 STEP 2-7：今のペアの、通貨強さの、差を出す
    if(g_strength.IsReady() && StringLen(_Symbol) == 6)
      {
      string base7 = StringSubstr(_Symbol, 0, 3);
      string quote7 = StringSubstr(_Symbol, 3, 3);
      double scoreBase7 = g_strength.GetScoreByCurrency(base7);
      double scoreQuote7 = g_strength.GetScoreByCurrency(quote7);
      double diff7 = scoreBase7 - scoreQuote7;
      double change7 = g_strength.GetDiffChange(base7, quote7);
      string changeTxt7 = "→横ばい";
      if(change7 >= 5.0) changeTxt7 = "↑拡大";
      else if(change7 <= -5.0) changeTxt7 = "↓縮小";
      lines[L] = StringFormat("  [通貨強さ 差] %s %.0f - %s %.0f = %+.0f %s (%+.0f) / 差が大きいほど、一方向に動きやすい",
                              base7, scoreBase7, quote7, scoreQuote7, diff7, changeTxt7, change7);
      clrs[L] = clrWheat; L++;
      }
   // 一番差が大きいペア：1位 - 8位
   if(g_strength.IsReady())
     {
      string strongC = g_strength.GetCurrency(0);
      string weakC = g_strength.GetCurrency(7);
      double maxDiff = g_strength.GetScoreByRank(0) - g_strength.GetScoreByRank(7);

      string pair1 = strongC + weakC;
      string pair2 = weakC + strongC;
      string maxPair = "";
      int maxDir = 0;
      for(int s = 0; s < g_symbolCount; s++)
        {
         if(g_symbols[s] == pair1) { maxPair = pair1; maxDir = 1; break; }
         if(g_symbols[s] == pair2) { maxPair = pair2; maxDir = -1; break; }
        }

      if(StringLen(maxPair) == 6)
        {
         lines[L] = StringFormat("  [通貨強さ 最大差] %s %s %+.0f / 1位 %s %.0f - 8位 %s %.0f",
                                 maxPair, (maxDir > 0 ? "↑" : "↓"), maxDiff,
                                 strongC, g_strength.GetScoreByRank(0),
                                 weakC, g_strength.GetScoreByRank(7));
         clrs[L] = (MathAbs(maxDiff) >= 40 ? clrAqua : clrWheat); L++;
        }
     }
   // A-3 STEP 4：H4レンジを、解説パネルに、1行だけ、出るようにする
   {
      int siRange = (idx >= 0 ? idx / g_tfCount : -1);
      if(siRange >= 0 && siRange < g_symbolCount)
        {
         int rangeState = g_h4RangeState[siRange];
         double slopeN = g_h4RangeSlopeNorm[siRange];
         double distN = g_h4RangeDistNorm[siRange];

         string rangeTxt = "";
         color rangeClr = clrWhite;
         if(rangeState == 2)
           {
            rangeTxt = "[H4強レンジ]";
            rangeClr = clrYellow;
           }
         else if(rangeState == 1)
           {
            rangeTxt = "[H4レンジ注意]";
            rangeClr = clrWheat;
           }

           else
           {
            // トレンドのときは、冒頭と同じ ▲▼■ にする
            if(g_h4RangeDir[siRange] > 0)
              {
               rangeTxt = "[H4トレンド▲]";
               rangeClr = clrDodgerBlue; // 上昇 = 青
              }
            else if(g_h4RangeDir[siRange] < 0)
              {
               rangeTxt = "[H4トレンド▼]";
               rangeClr = clrRed;        // 下降 = 赤
              }
            else
              {
               rangeTxt = "[H4トレンド■]";
               rangeClr = clrWhite;      // 横ばい = 白
              }
           } 
         
           lines[L] = StringFormat("  %s (傾き %.2f / 距離 %.2f) / H4 200EMA付近で、横ばいかどうか、の目安です",
                        rangeTxt, slopeN, distN);
           clrs[L] = rangeClr; L++;
        }
    }
   // STEP 1-1：今の時間帯を、1行だけ、出す
   {
    lines[L] = "  [時間帯] " + JSTSessionText();
    clrs[L] = clrWheat; L++;
   }    
 if(!isClean)
   {
   // 凡例：一覧の短い表記の意味
   lines[L] = "  [凡例] (浅戻り)=EMAまでの戻りが浅い / (深押し)=EMAまでの押しが深い。ゾーンの位置です";
   clrs[L] = clrWheat; L++;

   lines[L] = "  [凡例] ↗=買いダイバージェンス / ↘=売りダイバージェンス。価格とEMAの向きが逆";
   clrs[L] = clrWheat; L++;

   lines[L] = "  [凡例] AI 〇% / EQS 〇点 = 確率ではありません。形が、どれだけ揃ってるかの点数です";
   clrs[L] = clrWheat; L++;
   }
 
   // 損切り・利確ゾーン (詳細パネル)
   if(g_exit.ready)
     {
      lines[L] = StringFormat("  %s", EXIT_Text(g_exit));
      clrs[L] = clrWhite; L++;
      lines[L] = "  使い方: ポジションの損切り線を赤帯まで、利確線を緑/青帯までドラッグ";
      clrs[L] = clrWhite; L++;
     }
    } // ← if(!isClean) の終わり。通貨強さ〜EXITまで

   for(int j = 0; j < L; j++)
      SetDetailLine(j, L, lines[j], clrs[j]);

   for(int j = L; j < g_detailLineCount; j++)
      ObjectDelete(0, "CCOMP_Scan_Detail_" + IntegerToString(j));
   g_detailLineCount = L;
  }

int g_statLineCount = 0;

void DrawUiButton(const string name, const int idx, const string text, const color bg)
  {
   // idx = 上から何番目か。0=一番上、1=2番目...
   // 右端に縦に並べる。Xは全部同じ、Yだけ 24ずつ下げる
   if(ObjectFind(0, name) < 0)
     {
      ObjectCreate(0, name, OBJ_BUTTON, 0, 0, 0);
      ObjectSetInteger(0, name, OBJPROP_CORNER, CORNER_RIGHT_UPPER);
      ObjectSetInteger(0, name, OBJPROP_XSIZE, 128);
      ObjectSetInteger(0, name, OBJPROP_YSIZE, 20);
      ObjectSetInteger(0, name, OBJPROP_FONTSIZE, 9);
      ObjectSetInteger(0, name, OBJPROP_COLOR, clrWhite);
      ObjectSetInteger(0, name, OBJPROP_BORDER_COLOR, clrWheat);
      ObjectSetInteger(0, name, OBJPROP_SELECTABLE, false);
      ObjectSetInteger(0, name, OBJPROP_ZORDER, 100);
     }
   ObjectSetInteger(0, name, OBJPROP_XDISTANCE, g_btnPanelX);
   ObjectSetInteger(0, name, OBJPROP_YDISTANCE, g_btnPanelY + idx * 24);
   ObjectSetString(0, name, OBJPROP_TEXT, text);
   ObjectSetInteger(0, name, OBJPROP_BGCOLOR, bg);
   ObjectSetInteger(0, name, OBJPROP_STATE, false);
  }

void DrawStatsPanel()
  {
   // 前の、ハーモニックの、ボタンが、残ってたら、消す
   ObjectDelete(0, "CCOMP_Harm_BtnMode");
   // ページボタン
   // 「◀前へ」は削除。「次へ ▶」だけで1ページ目に戻る
   // 掴むところ：ここをドラッグすると、7個まとめて動く
   {
      string grip = "CCOMP_Scan_BtnGrip";
      if(ObjectFind(0, grip) < 0)
        {
         ObjectCreate(0, grip, OBJ_BUTTON, 0, 0, 0);
         ObjectSetInteger(0, grip, OBJPROP_CORNER, CORNER_RIGHT_UPPER);
         ObjectSetInteger(0, grip, OBJPROP_XSIZE, 128);
         ObjectSetInteger(0, grip, OBJPROP_YSIZE, 16);
         ObjectSetInteger(0, grip, OBJPROP_FONTSIZE, 8);
         ObjectSetInteger(0, grip, OBJPROP_COLOR, clrWheat);
         ObjectSetInteger(0, grip, OBJPROP_BORDER_COLOR, clrWheat);
         ObjectSetInteger(0, grip, OBJPROP_SELECTABLE, true);
         ObjectSetString(0, grip, OBJPROP_TEXT, "≡ スキャナー");
        }
      // 掴むところは、描画のたびに無理に戻さない
      // 動いてたら、そっちが正。g_btnPanel の方を合わせる
      {
       long curGX = ObjectGetInteger(0, grip, OBJPROP_XDISTANCE);
       long curGY = ObjectGetInteger(0, grip, OBJPROP_YDISTANCE);
       if(curGX != g_btnPanelX || curGY != g_btnPanelY - 20)
         {
          // まだ作ったばかりで位置が 0,0 のときだけ、初期位置に置く
          if(curGX == 0 && curGY == 0)
            {
             ObjectSetInteger(0, grip, OBJPROP_XDISTANCE, g_btnPanelX);
             ObjectSetInteger(0, grip, OBJPROP_YDISTANCE, g_btnPanelY - 20);
            }
          else
            {
             g_btnPanelX = (int)curGX;
             g_btnPanelY = (int)curGY + 20;
             GlobalVariableSet("CCOMP_UI_BTNPANELX", (double)g_btnPanelX);
             GlobalVariableSet("CCOMP_UI_BTNPANELY", (double)g_btnPanelY);
            }
         }
      }
      ObjectSetInteger(0, grip, OBJPROP_BGCOLOR, C'60,60,60');
   }

   DrawUiButton("CCOMP_Scan_BtnNext", 0, "次へ ▶", C'40,70,110');

   DrawUiButton("CCOMP_Scan_BtnFilter", 1,
                FilterModeText(),
                g_filterMode == 0 ? C'40,70,110' : C'110,70,40');
   DrawUiButton("CCOMP_Scan_BtnStats", 2,
                g_statsOn ? "検証パネル: 表示" : "検証パネル: 非表示",
                g_statsOn ? C'40,90,40' : C'70,70,70');
   DrawUiButton("CCOMP_Scan_BtnLog", 3,
                g_logOn ? "ログ記録: ON" : "ログ記録: OFF",
                g_logOn ? C'40,90,40' : C'110,40,40');
   DrawUiButton("CCOMP_Scan_BtnReport", 4, "CSV出力", C'40,70,110');
   DrawUiButton("CCOMP_Scan_BtnBB", 5, g_bbOn ? "A:BB ON" : "A:BB OFF", g_bbOn ? C'40,90,40' : C'70,70,70');
   DrawUiButton("CCOMP_Scan_BtnPivot", 6, g_pivotOn ? "B:Pivot ON" : "B:Pivot OFF", g_pivotOn ? C'40,90,40' : C'70,70,70');
   if(g_filterMode == 6)
     {
      ObjectsDeleteAll(0, "CCOMP_Scan_Stat_");
      g_statLineCount = 0;
      return;
     }
   if(!g_statsOn)
     {
      ObjectsDeleteAll(0, "CCOMP_Scan_Stat_");
      return;
     }

   string lines[];
   int n = 0;
   string head;
   if(!SLG_IsReady())
      head = "検証ログ: 無効(SLG_Enableをtrueにしてください)";
   else
     {
      n = SLG_GetStatLines(lines);
      head = StringFormat("検証ログ[%s]: 記録%d件 / 評価済%d行", SLG_IsOn() ? "記録中" : "停止中", SLG_EventCount(), SLG_DoneCount());
     }

   int total = 1 + (n > 0 ? n : 1);
   for(int j = 0; j < total; j++)
     {
      string name = "CCOMP_Scan_Stat_" + IntegerToString(j);
      string text;
      color  clr = clrWheat;
      if(j == 0)       { text = head; clr = clrWhite; }
      else if(n == 0)  { text = "  (評価済みのデータはまだありません)"; clr = clrWheat; }
      else             text = "  " + lines[j - 1];

      if(ObjectFind(0, name) < 0)
        {
         ObjectCreate(0, name, OBJ_LABEL, 0, 0, 0);
         ObjectSetInteger(0, name, OBJPROP_FONTSIZE, 9);
         ObjectSetString(0, name, OBJPROP_FONT, "MS Gothic");
         ObjectSetInteger(0, name, OBJPROP_SELECTABLE, false);
         ObjectSetInteger(0, name, OBJPROP_BACK, false);
         ObjectSetInteger(0, name, OBJPROP_CORNER, CORNER_RIGHT_UPPER);
         ObjectSetInteger(0, name, OBJPROP_ANCHOR, ANCHOR_RIGHT_UPPER);
        }
      ObjectSetInteger(0, name, OBJPROP_XDISTANCE, StatsX);
      ObjectSetInteger(0, name, OBJPROP_YDISTANCE, StatsY + 28 + j * 15);
      ObjectSetString(0, name, OBJPROP_TEXT, text);
      ObjectSetInteger(0, name, OBJPROP_COLOR, clr);
     }

   for(int j = total; j < g_statLineCount; j++)
      ObjectDelete(0, "CCOMP_Scan_Stat_" + IntegerToString(j));
   g_statLineCount = total;
  }

  void DrawWolfeChart()
    {
   if(g_filterMode == 6)
     {
      WLF_ClearDrawing();
      return;
     }
   if(!WLF_Enable || !WLF_DrawOnChart)
     {
      WLF_ClearDrawing();
      return;
     }
   ENUM_TIMEFRAMES curTF = (ENUM_TIMEFRAMES)_Period;
   int idx = -1;
   for(int i = 0; i < g_scanTotal; i++)
      if(g_scan[i].symbol == _Symbol && g_scan[i].tf == curTF) { idx = i; break; }

   if(idx < 0 || !g_wlf[idx].ready || !g_wlf[idx].found)
     {
      WLF_ClearDrawing();
      return;
     }
   WLF_DrawPattern(g_wlf[idx]);
  }

void DrawHarmonicChart()
  {
   if(g_filterMode == 6)
     {
      HARM_ClearDrawing();
      return;
     }
   if(!HARM_Enable || !HARM_DrawOnChart)
     {
      HARM_ClearDrawing();
      return;
     }
   ENUM_TIMEFRAMES curTF = (ENUM_TIMEFRAMES)_Period;
   int idx = -1;
   for(int i = 0; i < g_scanTotal; i++)
      if(g_scan[i].symbol == _Symbol && g_scan[i].tf == curTF) { idx = i; break; }

   if(idx < 0 || !g_harm[idx].ready || !g_harm[idx].found)
     {
      HARM_ClearDrawing();
      return;
     }
   HARM_DrawPattern(g_harm[idx], g_harmDrawMode);
  }

int g_wickLineCount = 0;

void DrawWickPanel()
{
   if(g_filterMode == 6)
     {
      ObjectsDeleteAll(0, "CCOMP_Wick_");
      g_wickLineCount = 0;
      return;
     }
   if(!UseWickDetector)
     {
      ObjectsDeleteAll(0, "CCOMP_Wick_");
      g_wickLineCount = 0;
      return;
     }

   string btnClear = "CCOMP_Wick_BtnClear";
   if(ObjectFind(0, btnClear) < 0)
     {
      ObjectCreate(0, btnClear, OBJ_BUTTON, 0, 0, 0);
      ObjectSetInteger(0, btnClear, OBJPROP_CORNER, CORNER_RIGHT_LOWER);
      ObjectSetInteger(0, btnClear, OBJPROP_XDISTANCE, WickBtnX);
      ObjectSetInteger(0, btnClear, OBJPROP_YDISTANCE, WickBtnY+5);
      ObjectSetInteger(0, btnClear, OBJPROP_XSIZE, 80);
      ObjectSetInteger(0, btnClear, OBJPROP_YSIZE, 18);
      ObjectSetInteger(0, btnClear, OBJPROP_FONTSIZE, 8);
      ObjectSetString(0, btnClear, OBJPROP_FONT, "Consolas");
      ObjectSetInteger(0, btnClear, OBJPROP_SELECTABLE, false);
      ObjectSetInteger(0, btnClear, OBJPROP_HIDDEN, true);
     }
   string btnText = g_wickHL_On ? "強調: ON" : "強調: OFF";
   ObjectSetString(0, btnClear, OBJPROP_TEXT, btnText);
   ObjectSetInteger(0, btnClear, OBJPROP_BGCOLOR, g_wickHL_On ? clrDarkSlateGray : clrDimGray);
   ObjectSetInteger(0, btnClear, OBJPROP_COLOR, clrWhite);
   ObjectSetInteger(0, btnClear, OBJPROP_BORDER_COLOR, clrWheat);
   ObjectSetInteger(0, btnClear, OBJPROP_STATE, false);

   string titleName = "CCOMP_Wick_Title";
   if(ObjectFind(0, titleName) < 0)
     {
      ObjectCreate(0, titleName, OBJ_LABEL, 0, 0, 0);
      ObjectSetInteger(0, titleName, OBJPROP_FONTSIZE, 10);
      ObjectSetString(0, titleName, OBJPROP_FONT, "Consolas");
      ObjectSetInteger(0, titleName, OBJPROP_SELECTABLE, false);
      ObjectSetInteger(0, titleName, OBJPROP_CORNER, CORNER_RIGHT_LOWER);
      ObjectSetInteger(0, titleName, OBJPROP_ANCHOR, ANCHOR_RIGHT_LOWER);
     }
   ObjectSetInteger(0, titleName, OBJPROP_XDISTANCE, WickBtnX + 35);
   ObjectSetInteger(0, titleName, OBJPROP_YDISTANCE, WickBtnY - 8);
   ObjectSetString(0, titleName, OBJPROP_TEXT, StringFormat("最新%d件 (×%.1f / ≥%.0f%%)", g_wickHistoryCount, WickRangeMult, WickMinRatio * 100));
   ObjectSetInteger(0, titleName, OBJPROP_COLOR, clrYellow);

   int shown = MathMin(g_wickHistoryCount, 20);
   for(int r = 0; r < shown; r++)
     {
      string name = "CCOMP_Wick_Row_" + IntegerToString(r);
      if(ObjectFind(0, name) < 0)
        {
         ObjectCreate(0, name, OBJ_LABEL, 0, 0, 0);
         ObjectSetInteger(0, name, OBJPROP_FONTSIZE, 9);
         ObjectSetString(0, name, OBJPROP_FONT, "Consolas");
         ObjectSetInteger(0, name, OBJPROP_CORNER, CORNER_RIGHT_LOWER);
         ObjectSetInteger(0, name, OBJPROP_ANCHOR, ANCHOR_RIGHT_LOWER);
        }

      ObjectSetInteger(0, name, OBJPROP_SELECTABLE, true);
      ObjectSetInteger(0, name, OBJPROP_HIDDEN, true);
      ObjectSetInteger(0, name, OBJPROP_ZORDER, 100);

      WICK_HistoryItem item = g_wickHistory[r];
      string tfName = EnumToString(item.tf);
      StringReplace(tfName, "PERIOD_", "");

      int offset = (int)((TimeGMT() - TimeTradeServer()) / 3600) + 9;
      datetime jstTime = item.barTime + (datetime)(offset * 3600);
      string timeStr = TimeToString(jstTime, TIME_MINUTES);

      string text = StringFormat("%-9s %-4s %s髭 %s 割合%.0f%% 倍率%.1f",
                                 item.symbol, tfName,
                                 item.isUpper ? "上" : "下",
                                 timeStr,
                                 item.wickRatio * 100, item.multiplier);

      ObjectSetInteger(0, name, OBJPROP_XDISTANCE, 10);
      ObjectSetInteger(0, name, OBJPROP_YDISTANCE, 30 + r * 14);
      ObjectSetString(0, name, OBJPROP_TEXT, text);
      ObjectSetInteger(0, name, OBJPROP_COLOR, item.isUpper ? clrRed : clrLime);
     }

   for(int r = shown; r < g_wickLineCount; r++)
      ObjectDelete(0, "CCOMP_Wick_Row_" + IntegerToString(r));
   g_wickLineCount = shown;
}

void DrawWickHighlights()
{
   if(!WickHighlightEnable || !g_wickHL_On)
     {
      ObjectsDeleteAll(0, "CCOMP_WickHL_");
      return;
     }

   datetime barSec = (datetime)PeriodSeconds(_Period);

   for(int h = 0; h < g_wickHistoryCount; h++)
     {
      if(g_wickHistory[h].symbol == _Symbol && g_wickHistory[h].tf == _Period)
        {
         datetime barTime = g_wickHistory[h].barTime;
         string objName = "CCOMP_WickHL_" + IntegerToString((long)barTime);

         int barIndex = iBarShift(_Symbol, _Period, barTime);
         if(barIndex < 0)
            continue;

         double high = iHigh(_Symbol, _Period, barIndex);
         double low  = iLow(_Symbol, _Period, barIndex);
         datetime t2 = barTime + barSec;

         if(ObjectFind(0, objName) < 0)
            ObjectCreate(0, objName, OBJ_RECTANGLE, 0, barTime, high, t2, low);

         ObjectSetInteger(0, objName, OBJPROP_TIME, 0, barTime);
         ObjectSetInteger(0, objName, OBJPROP_TIME, 1, t2);
         ObjectSetDouble(0, objName, OBJPROP_PRICE, 0, high);
         ObjectSetDouble(0, objName, OBJPROP_PRICE, 1, low);
         ObjectSetInteger(0, objName, OBJPROP_COLOR, WickHighlightColor);
         ObjectSetInteger(0, objName, OBJPROP_STYLE, STYLE_SOLID);
         ObjectSetInteger(0, objName, OBJPROP_WIDTH, WickHighlightWidth);
         ObjectSetInteger(0, objName, OBJPROP_FILL, false);
         ObjectSetInteger(0, objName, OBJPROP_BACK, true);
         ObjectSetInteger(0, objName, OBJPROP_SELECTABLE, false);
         ObjectSetInteger(0, objName, OBJPROP_HIDDEN, true);
        }
     }
}