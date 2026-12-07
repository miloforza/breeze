package app.melo.music;

import android.app.LocaleManager;
import android.content.Context;
import android.content.SharedPreferences;
import android.content.res.Configuration;
import android.content.res.Resources;
import android.os.Build;
import android.os.LocaleList;
import java.util.Locale;

final class BreezeLanguage {
    private BreezeLanguage() {}

    static String systemLanguage(Context context) {
        LocaleList locales = Resources.getSystem().getConfiguration().getLocales();
        if (Build.VERSION.SDK_INT >= 33) {
            LocaleManager manager = context.getSystemService(LocaleManager.class);
            if (manager != null) locales = manager.getSystemLocales();
        }
        return locales.isEmpty() ? "" : locales.get(0).toLanguageTag();
    }

    /** Non-GPS country resolution from timezone (so en-US devices in BR still get BR) or locale. */
    static String systemCountry(Context context) {
        String tz = java.util.TimeZone.getDefault().getID();
        if (tz != null) {
            if (tz.equals("America/Sao_Paulo") || tz.equals("America/Fortaleza") || tz.equals("America/Recife")
                    || tz.equals("America/Bahia") || tz.equals("America/Belem") || tz.equals("America/Manaus")
                    || tz.equals("America/Cuiaba") || tz.equals("America/Porto_Velho") || tz.equals("America/Boa_Vista")
                    || tz.equals("America/Campo_Grande") || tz.equals("America/Rio_Branco") || tz.equals("America/Maceio")
                    || tz.equals("America/Araguaina") || tz.equals("America/Santarem") || tz.equals("America/Noronha")) return "BR";
            if (tz.equals("Asia/Tokyo")) return "JP";
            if (tz.equals("Asia/Seoul")) return "KR";
            if (tz.equals("Europe/London")) return "GB";
            if (tz.equals("Europe/Lisbon") || tz.equals("Atlantic/Madeira") || tz.equals("Atlantic/Azores")) return "PT";
            if (tz.equals("Europe/Madrid")) return "ES";
            if (tz.equals("Europe/Paris")) return "FR";
            if (tz.equals("Europe/Berlin")) return "DE";
            if (tz.equals("America/Mexico_City") || tz.equals("America/Monterrey") || tz.equals("America/Tijuana")) return "MX";
            if (tz.equals("America/Argentina/Buenos_Aires") || tz.equals("America/Buenos_Aires")) return "AR";
            if (tz.equals("America/Bogota")) return "CO";
            if (tz.equals("Africa/Lagos")) return "NG";
            if (tz.equals("Africa/Johannesburg")) return "ZA";
            if (tz.equals("Asia/Kolkata") || tz.equals("Asia/Calcutta")) return "IN";
            if (tz.equals("Asia/Riyadh")) return "SA";
            if (tz.equals("Africa/Cairo")) return "EG";
            if (tz.equals("America/New_York") || tz.equals("America/Chicago") || tz.equals("America/Denver")
                    || tz.equals("America/Los_Angeles") || tz.equals("America/Phoenix")) return "US";
        }
        LocaleList locales = Resources.getSystem().getConfiguration().getLocales();
        if (!locales.isEmpty()) {
            String country = locales.get(0).getCountry();
            if (country != null && country.matches("[A-Za-z]{2}")) return country.toUpperCase(Locale.ROOT);
        }
        String fallback = Locale.getDefault().getCountry();
        return fallback != null && fallback.matches("[A-Za-z]{2}") ? fallback.toUpperCase(Locale.ROOT) : "";
    }

    static void save(Context context, String choice) {
        if (!"en".equals(choice) && !"pt-BR".equals(choice) && !"system".equals(choice)) return;
        SharedPreferences preferences = preferences(context);
        if (!choice.equals(preferences.getString("language", "system"))) {
            preferences.edit().putString("language", choice).apply();
        }
    }

    /** 0.6.59: one translated context per caller, reused until the language or its configuration changes.
     *  The player asked for a new one with every update (a new AssetManager on the main thread each time). */
    private static final java.util.WeakHashMap<Context, Object[]> LOCALIZED = new java.util.WeakHashMap<>();

    static Context localized(Context context) {
        String choice = preferences(context).getString("language", "system");
        Locale locale = Locale.forLanguageTag("system".equals(choice) ? systemLanguage(context) : choice);
        Locale supported = "pt".equals(locale.getLanguage()) ? Locale.forLanguageTag("pt-BR") : Locale.ENGLISH;
        Configuration base = context.getResources().getConfiguration();
        synchronized (LOCALIZED) {
            Object[] cached = LOCALIZED.get(context);
            if (cached != null && supported.equals(cached[0]) && base.equals(cached[1])) return (Context) cached[2];
        }
        Configuration configuration = new Configuration(base);
        configuration.setLocales(new LocaleList(supported));
        Context localized = context.createConfigurationContext(configuration);
        synchronized (LOCALIZED) { LOCALIZED.put(context, new Object[]{supported, new Configuration(base), localized}); }
        return localized;
    }

    private static SharedPreferences preferences(Context context) {
        return context.getSharedPreferences("breeze_ui", Context.MODE_PRIVATE);
    }
}
