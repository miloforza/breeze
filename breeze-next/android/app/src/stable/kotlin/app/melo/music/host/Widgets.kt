package app.melo.music.host

import app.melo.music.BreezeWidgetLargeProvider
import app.melo.music.BreezeWidgetProvider

val smallWidget: Class<out WidgetProvider> = BreezeWidgetProvider::class.java
val largeWidget: Class<out WidgetProvider> = BreezeWidgetLargeProvider::class.java
