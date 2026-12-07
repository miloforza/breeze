package app.melo.music;

import android.content.Context;
import android.content.SharedPreferences;
import android.security.keystore.KeyGenParameterSpec;
import android.security.keystore.KeyProperties;
import android.util.Base64;
import java.nio.charset.StandardCharsets;
import java.security.KeyStore;
import java.security.MessageDigest;
import java.util.Locale;
import javax.crypto.Cipher;
import javax.crypto.KeyGenerator;
import javax.crypto.SecretKey;
import javax.crypto.spec.GCMParameterSpec;
import org.json.JSONArray;
import org.json.JSONObject;

/**
 * 0.6.53: the copy of an account's backup codes kept on this phone, so they can be viewed later
 * with the screen lock (MainActivity asks for it before {@link #reveal}). The codes are encrypted
 * with an AES key that never leaves Android Keystore, and the app's data is excluded from backups
 * (allowBackup=false). Entries are kept per email, so they survive signing out: a forgotten
 * password can still be reset from this phone.
 */
public final class BackupCodesVault {
    /** Encrypts and decrypts the code list. Tests swap in a plain one, since Robolectric has no Keystore. */
    interface Sealer {
        String seal(String plain) throws Exception;
        String open(String sealed) throws Exception;
    }

    private static final String PREFS = "breeze_backup_codes";
    private static final String KEY_ALIAS = "breeze_backup_codes_v1";

    private final SharedPreferences prefs;
    private final Sealer sealer;

    public BackupCodesVault(Context context) {
        this(context, new KeystoreSealer());
    }

    BackupCodesVault(Context context, Sealer sealer) {
        this.prefs = context.getApplicationContext().getSharedPreferences(PREFS, Context.MODE_PRIVATE);
        this.sealer = sealer;
    }

    static String normalizeEmail(String email) {
        return email == null ? "" : email.trim().toLowerCase(Locale.ROOT);
    }

    static String normalizeCode(String code) {
        return code == null ? "" : code.replaceAll("[^A-Za-z0-9]", "").toUpperCase(Locale.ROOT);
    }

    private static String keyFor(String email) throws Exception {
        byte[] digest = MessageDigest.getInstance("SHA-256").digest(normalizeEmail(email).getBytes(StandardCharsets.UTF_8));
        StringBuilder hex = new StringBuilder("codes.");
        for (byte b : digest) hex.append(String.format(Locale.ROOT, "%02x", b));
        return hex.toString();
    }

    /** Replaces the codes kept for this email with a new set (in slot order). */
    public synchronized void save(String userId, String email, long createdAt, JSONArray codes) throws Exception {
        if (normalizeEmail(email).isEmpty() || codes == null || codes.length() == 0) return;
        JSONObject entry = new JSONObject()
                .put("userId", userId == null ? "" : userId)
                .put("createdAt", createdAt)
                .put("sealed", sealer.seal(codes.toString()))
                .put("usedSlots", new JSONArray());
        prefs.edit().putString(keyFor(email), entry.toString()).commit();
    }

    private JSONObject entry(String email) throws Exception {
        String raw = prefs.getString(keyFor(email), "");
        return raw == null || raw.isEmpty() ? null : new JSONObject(raw);
    }

    /** Whether this phone keeps codes for the email, and which set (no codes are read). */
    public synchronized JSONObject local(String email) throws Exception {
        JSONObject entry = normalizeEmail(email).isEmpty() ? null : entry(email);
        return PlaybackService.object("saved", entry != null, "createdAt", entry == null ? 0 : entry.optLong("createdAt"));
    }

    /** The codes and the ones this phone already used. Call only after the screen lock was confirmed. */
    public synchronized JSONObject reveal(String email) throws Exception {
        JSONObject entry = entry(email);
        if (entry == null) throw new IllegalStateException("No backup codes are saved on this phone.");
        JSONArray codes = new JSONArray(sealer.open(entry.getString("sealed")));
        JSONArray usedSlots = entry.optJSONArray("usedSlots");
        JSONArray usedCodes = new JSONArray();
        if (usedSlots != null) {
            for (int i = 0; i < usedSlots.length(); i++) {
                int slot = usedSlots.optInt(i);
                if (slot >= 1 && slot <= codes.length()) usedCodes.put(codes.getString(slot - 1));
            }
        }
        return PlaybackService.object("codes", codes, "createdAt", entry.optLong("createdAt"), "usedCodes", usedCodes);
    }

    /** After a reset with one of these codes, remember it is spent so it is not offered again. */
    public synchronized void markUsed(String email, String code) {
        try {
            JSONObject entry = entry(email);
            if (entry == null) return;
            String wanted = normalizeCode(code);
            JSONArray codes = new JSONArray(sealer.open(entry.getString("sealed")));
            JSONArray usedSlots = entry.optJSONArray("usedSlots");
            if (usedSlots == null) usedSlots = new JSONArray();
            for (int i = 0; i < codes.length(); i++) {
                if (normalizeCode(codes.getString(i)).equals(wanted)) {
                    usedSlots.put(i + 1);
                    entry.put("usedSlots", usedSlots);
                    prefs.edit().putString(keyFor(email), entry.toString()).commit();
                    return;
                }
            }
        } catch (Exception ignored) {
            // The server is the authority on used codes; this is only a hint for the code picker.
        }
    }

    /** AES-256-GCM with a non-exportable Android Keystore key. Output: base64(iv) + ":" + base64(ciphertext). */
    static final class KeystoreSealer implements Sealer {
        private SecretKey key() throws Exception {
            KeyStore keyStore = KeyStore.getInstance("AndroidKeyStore");
            keyStore.load(null);
            KeyStore.Entry existing = keyStore.getEntry(KEY_ALIAS, null);
            if (existing instanceof KeyStore.SecretKeyEntry) return ((KeyStore.SecretKeyEntry) existing).getSecretKey();
            KeyGenerator generator = KeyGenerator.getInstance(KeyProperties.KEY_ALGORITHM_AES, "AndroidKeyStore");
            generator.init(new KeyGenParameterSpec.Builder(KEY_ALIAS, KeyProperties.PURPOSE_ENCRYPT | KeyProperties.PURPOSE_DECRYPT)
                    .setBlockModes(KeyProperties.BLOCK_MODE_GCM)
                    .setEncryptionPaddings(KeyProperties.ENCRYPTION_PADDING_NONE)
                    .setKeySize(256)
                    .build());
            return generator.generateKey();
        }

        @Override public String seal(String plain) throws Exception {
            Cipher cipher = Cipher.getInstance("AES/GCM/NoPadding");
            cipher.init(Cipher.ENCRYPT_MODE, key());
            byte[] sealed = cipher.doFinal(plain.getBytes(StandardCharsets.UTF_8));
            return Base64.encodeToString(cipher.getIV(), Base64.NO_WRAP) + ":" + Base64.encodeToString(sealed, Base64.NO_WRAP);
        }

        @Override public String open(String sealed) throws Exception {
            String[] parts = sealed.split(":", 2);
            if (parts.length != 2) throw new IllegalStateException("The saved backup codes could not be read.");
            Cipher cipher = Cipher.getInstance("AES/GCM/NoPadding");
            cipher.init(Cipher.DECRYPT_MODE, key(), new GCMParameterSpec(128, Base64.decode(parts[0], Base64.NO_WRAP)));
            return new String(cipher.doFinal(Base64.decode(parts[1], Base64.NO_WRAP)), StandardCharsets.UTF_8);
        }
    }
}
