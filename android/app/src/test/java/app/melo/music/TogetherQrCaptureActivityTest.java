package app.melo.music;

import static org.junit.Assert.assertEquals;

import android.app.Application;
import android.content.Intent;

import com.google.zxing.client.android.Intents;
import com.journeyapps.barcodescanner.DecoratedBarcodeView;
import com.journeyapps.barcodescanner.camera.CameraSettings;
import org.junit.Test;
import org.junit.runner.RunWith;
import org.robolectric.Robolectric;
import org.robolectric.RobolectricTestRunner;
import org.robolectric.android.controller.ActivityController;
import org.robolectric.annotation.Config;

@RunWith(RobolectricTestRunner.class)
@Config(sdk = 33, application = Application.class)
public final class TogetherQrCaptureActivityTest {
    @Test
    public void scanIntentLeavesContinuousFocusConfiguredBeforeOpeningCamera() {
        Intent scan = new Intent(Intents.Scan.ACTION).putExtra(Intents.Scan.CAMERA_ID, 0);
        try (ActivityController<TogetherQrCaptureActivity> controller =
                     Robolectric.buildActivity(TogetherQrCaptureActivity.class, scan)) {
            TogetherQrCaptureActivity activity = controller.create().get();
            DecoratedBarcodeView scanner = activity.findViewById(com.google.zxing.client.android.R.id.zxing_barcode_scanner);
            CameraSettings settings = scanner.getBarcodeView().getCameraSettings();
            assertEquals(0, settings.getRequestedCameraId());
            assertEquals(CameraSettings.FocusMode.CONTINUOUS, settings.getFocusMode());
        }
    }
}
