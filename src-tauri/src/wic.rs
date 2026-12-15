//! Windows Imaging Component supplies optional codecs and bounded thumbnails.
use windows::Win32::{Graphics::Imaging::*, System::Com::*};

struct Apartment(bool);
impl Drop for Apartment {
    fn drop(&mut self) {
        if self.0 {
            // Balance successful CoInitializeEx calls on this worker only.
            unsafe { CoUninitialize() };
        }
    }
}

pub fn decode(bytes: &[u8], preview: bool) -> Result<Vec<u8>, ()> {
    // The stream borrows bytes. All COM objects are dropped before we return.
    let (w, h, pixels) = unsafe {
        let _apt = Apartment(CoInitializeEx(None, COINIT_MULTITHREADED).is_ok());
        let factory: IWICImagingFactory =
            CoCreateInstance(&CLSID_WICImagingFactory, None, CLSCTX_INPROC_SERVER)
                .map_err(|_| ())?;
        let stream = factory.CreateStream().map_err(|_| ())?;
        stream.InitializeFromMemory(bytes).map_err(|_| ())?;
        let decoder = factory
            .CreateDecoderFromStream(&stream, std::ptr::null(), WICDecodeMetadataCacheOnDemand)
            .map_err(|_| ())?;
        let frame = decoder.GetFrame(0).map_err(|_| ())?;
        let (mut w, mut h) = (0, 0);
        frame.GetSize(&mut w, &mut h).map_err(|_| ())?;
        if w == 0 || h == 0 || u64::from(w) * u64::from(h) > 40_000_000 {
            return Err(());
        }
        let pixels = if preview && (w > 200 || h > 288) {
            let scale = (200.0 / w as f64).min(288.0 / h as f64);
            w = ((w as f64 * scale).round() as u32).max(1);
            h = ((h as f64 * scale).round() as u32).max(1);
            let scaler = factory.CreateBitmapScaler().map_err(|_| ())?;
            scaler
                .Initialize(&frame, w, h, WICBitmapInterpolationModeFant)
                .map_err(|_| ())?;
            WICConvertBitmapSource(&GUID_WICPixelFormat32bppRGBA, &scaler)
        } else {
            WICConvertBitmapSource(&GUID_WICPixelFormat32bppRGBA, &frame)
        }
        .map_err(|_| ())?;
        let mut buffer = vec![0; (w * h * 4) as usize];
        pixels
            .CopyPixels(std::ptr::null(), w * 4, &mut buffer)
            .map_err(|_| ())?;
        (w, h, buffer)
    };
    let mut output = Vec::new();
    let mut encoder = png::Encoder::new(&mut output, w, h);
    encoder.set_color(png::ColorType::Rgba);
    encoder.set_depth(png::BitDepth::Eight);
    encoder.set_compression(png::Compression::Fast);
    encoder
        .write_header()
        .map_err(|_| ())?
        .write_image_data(&pixels)
        .map_err(|_| ())?;
    Ok(output)
}
