package app.melo.music;

import android.os.Bundle;

import com.journeyapps.barcodescanner.CaptureActivity;
import com.journeyapps.barcodescanner.DecoratedBarcodeView;
import com.journeyapps.barcodescanner.camera.CameraSettings;

/** Keep focus on the host display as the listener moves their phone. */
public final class TogetherQrCaptureActivity extends CaptureActivity {
    @Override
    protected void onCreate(Bundle savedInstanceState) {
        super.onCreate(savedInstanceState);
        // CaptureManager installs new camera settings from the scan intent during onCreate.
        // Apply focus to those settings before onResume opens the camera.
        DecoratedBarcodeView scanner = findViewById(com.google.zxing.client.android.R.id.zxing_barcode_scanner);
        scanner.getBarcodeView().getCameraSettings().setFocusMode(CameraSettings.FocusMode.CONTINUOUS);
    }
}
