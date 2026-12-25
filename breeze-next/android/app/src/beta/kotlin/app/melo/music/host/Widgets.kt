package app.melo.music.host

class BreezeWidgetProvider : WidgetProvider()
class BreezeWidgetLargeProvider : WidgetProvider()

val smallWidget: Class<out WidgetProvider> = BreezeWidgetProvider::class.java
val largeWidget: Class<out WidgetProvider> = BreezeWidgetLargeProvider::class.java
