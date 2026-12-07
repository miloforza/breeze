package app.melo.music;

import android.content.Context;
import android.content.pm.PackageInfo;
import android.content.pm.PackageManager;
import android.content.pm.Signature;
import android.os.Build;
import androidx.core.content.pm.PackageInfoCompat;
import java.io.File;
import java.io.FileInputStream;
import java.io.IOException;
import java.security.MessageDigest;
import java.security.NoSuchAlgorithmException;

final class BreezeUpdateFiles {
    static final String CERTIFICATE = "ca26aa07ee9eae9699cf3f7973d31aa7ee6a2f64955aadb0b597f168fecc6d76";

    private BreezeUpdateFiles() {}

    static File finalApk(Context context, BreezeUpdateFeed.Asset asset) {
        return new File(context.getFilesDir(), "updates/verified/" + asset.key() + ".apk");
    }

    static File incoming(Context context) {
        return new File(context.getFilesDir(), "updates/incoming");
    }

    static MessageDigest sha256() {
        try {
            return MessageDigest.getInstance("SHA-256");
        } catch (NoSuchAlgorithmException impossible) {
            throw new AssertionError(impossible);
        }
    }

    static String hex(byte[] bytes) {
        StringBuilder text = new StringBuilder(bytes.length * 2);
        for (byte value : bytes) {
            text.append(Character.forDigit((value & 0xf0) >>> 4, 16));
            text.append(Character.forDigit(value & 0x0f, 16));
        }
        return text.toString();
    }

    static boolean hasExpectedBytes(File file, BreezeUpdateFeed.Asset asset) throws IOException {
        if (!file.isFile() || file.length() != asset.size()) return false;
        MessageDigest digest = sha256();
        try (FileInputStream in = new FileInputStream(file)) {
            byte[] buffer = new byte[64 * 1024];
            for (int count; (count = in.read(buffer)) != -1;) digest.update(buffer, 0, count);
        }
        return asset.sha256().equals(hex(digest.digest()));
    }

    @SuppressWarnings("deprecation")
    static boolean matchesArchive(Context context, File apk, BreezeUpdateFeed.Asset asset) {
        int flag = Build.VERSION.SDK_INT >= 28 ? PackageManager.GET_SIGNING_CERTIFICATES : PackageManager.GET_SIGNATURES;
        PackageInfo archive = context.getPackageManager().getPackageArchiveInfo(apk.getPath(), flag);
        if (archive == null || !BuildConfig.APPLICATION_ID.equals(archive.packageName)
                || !asset.versionName().equals(archive.versionName)
                || PackageInfoCompat.getLongVersionCode(archive) != asset.versionCode()
                || asset.versionCode() <= BuildConfig.VERSION_CODE) return false;
        Signature[] signers = Build.VERSION.SDK_INT >= 28
                ? archive.signingInfo == null ? null : archive.signingInfo.getApkContentsSigners()
                : archive.signatures;
        return signers != null && signers.length == 1
                && CERTIFICATE.equals(hex(sha256().digest(signers[0].toByteArray())));
    }
}
