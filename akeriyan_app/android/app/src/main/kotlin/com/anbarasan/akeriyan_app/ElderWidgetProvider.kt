package com.anbarasan.akeriyan_app

import android.appwidget.AppWidgetManager
import android.content.Context
import android.content.SharedPreferences
import android.graphics.Color
import android.net.Uri
import android.view.View
import android.widget.RemoteViews
import es.antonborri.home_widget.HomeWidgetLaunchIntent
import es.antonborri.home_widget.HomeWidgetProvider

/// Home-screen widget: a compact live view of the Scalp Terminal — price,
/// change, signal, bias, timeframe confluence and the open trade. Tapping it
/// opens the app straight to the terminal.
class ElderWidgetProvider : HomeWidgetProvider() {

    private fun biasColor(v: String): Int = when {
        v.startsWith("Bull") -> Color.parseColor("#34D399")
        v.startsWith("Bear") -> Color.parseColor("#F26D6D")
        else -> Color.parseColor("#8A90A0")
    }

    override fun onUpdate(
        context: Context,
        appWidgetManager: AppWidgetManager,
        appWidgetIds: IntArray,
        widgetData: SharedPreferences
    ) {
        appWidgetIds.forEach { id ->
            val views = RemoteViews(context.packageName, R.layout.elder_widget)
            fun g(k: String, d: String) = widgetData.getString(k, d) ?: d

            val verdict = g("w_verdict", "—")
            val side = g("w_side", "—")
            val conf = g("w_conf", "")
            val bias = g("w_bias", "—")
            val confluence = g("w_confluence", "—")
            val changeUp = g("w_changeup", "1") == "1"

            views.setTextViewText(R.id.tv_symbol, g("w_symbol", "—"))
            views.setTextViewText(R.id.tv_price, g("w_price", "—"))
            views.setTextViewText(R.id.tv_change, g("w_change", "—"))
            views.setTextViewText(R.id.tv_verdict, verdict)
            views.setTextViewText(R.id.tv_signal, g("w_signal", "—"))
            views.setTextViewText(R.id.tv_bias, bias)
            views.setTextViewText(R.id.tv_confluence, confluence)
            views.setTextViewText(R.id.tv_sub, g("w_sub", "Tap to open the terminal"))
            views.setTextViewText(R.id.tv_updated, g("w_updated", "—"))

            // colors
            val verdictColor = when (verdict) {
                "TAKE" -> Color.parseColor("#34D399")
                "AVOID" -> Color.parseColor("#F26D6D")
                "CAUTION" -> Color.parseColor("#E0A83B")
                else -> Color.parseColor("#8A90A0")
            }
            views.setTextColor(R.id.tv_verdict, verdictColor)
            views.setTextColor(
                R.id.tv_change,
                if (changeUp) Color.parseColor("#34D399") else Color.parseColor("#F26D6D")
            )
            views.setTextColor(R.id.tv_bias, biasColor(bias))
            views.setTextColor(
                R.id.tv_confluence,
                if (confluence == "Aligned") Color.parseColor("#34D399")
                else Color.parseColor("#E0A83B")
            )
            views.setTextColor(
                R.id.tv_signal,
                when (side) {
                    "LONG" -> Color.parseColor("#34D399")
                    "SHORT" -> Color.parseColor("#F26D6D")
                    else -> Color.parseColor("#C7CBD4")
                }
            )

            // active-trade block
            val tradeOn = g("w_trade_on", "0") == "1"
            if (tradeOn) {
                views.setViewVisibility(R.id.trade_box, View.VISIBLE)
                views.setTextViewText(R.id.tv_trade_side, g("w_trade_side", "—"))
                views.setTextViewText(R.id.tv_trade_levels, g("w_trade_levels", "—"))
                views.setTextColor(
                    R.id.tv_trade_side,
                    if (g("w_trade_side", "").startsWith("LONG"))
                        Color.parseColor("#34D399") else Color.parseColor("#F26D6D")
                )
                val prog = g("w_trade_prog", "0").toIntOrNull() ?: 0
                views.setProgressBar(R.id.trade_prog, 100, prog, false)
            } else {
                views.setViewVisibility(R.id.trade_box, View.GONE)
            }

            // tap -> open the terminal
            val pending = HomeWidgetLaunchIntent.getActivity(
                context,
                MainActivity::class.java,
                Uri.parse("elderwand://terminal")
            )
            views.setOnClickPendingIntent(R.id.widget_root, pending)

            appWidgetManager.updateAppWidget(id, views)
        }
    }
}
