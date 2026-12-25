package app.melo.music.host

import android.os.Bundle
import com.journeyapps.barcodescanner.CaptureActivity
import com.journeyapps.barcodescanner.DecoratedBarcodeView
import com.journeyapps.barcodescanner.camera.CameraSettings

/** Breeze Together and sign-in QR scanner. Continuous focus follows the phone as it moves. */
class QrScanActivity : CaptureActivity() {
    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        findViewById<DecoratedBarcodeView>(com.google.zxing.client.android.R.id.zxing_barcode_scanner)
            .barcodeView.cameraSettings.focusMode = CameraSettings.FocusMode.CONTINUOUS
    }
}
