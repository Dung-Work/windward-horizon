# Windward Horizon - Credits & Licenses

## Model
- **Cessna 172P** - c172p-team (FlightGear), https://github.com/c172p-team/c172p
  License: **GPL-2.0** (see `res/assets/models/LICENSE-GPL-2.0.txt`).
  ⚠ GPL là giấy phép copyleft: nếu phát hành game thương mại đóng mã nguồn, cần xem xét lại (thay model, hoặc tuân thủ GPL).
  Model được xử lý lúc chạy (gộp surface, tách cánh quạt) trong `res/scripts/PlaneModel.gd`.

## Audio
- **Sea waves** - Ganesh Mohan T, Wikimedia Commons, **CC BY-SA 4.0** (cần ghi công): https://commons.wikimedia.org/wiki/File:Sea_waves.wav
- **Seagull** - Rango Mango, OpenGameArt "Solo Seagull Sound Effects", CC0
- **Propeller plane** - Joseph SARDIN, BigSoundBank #2478, CC0
  (đã khử Doppler, chuẩn hoá biên độ, cắt loop và tạo 3 lớp RPM bằng script `tools/make_audio.py`)

## Code
- Toàn bộ script/shader trong `res/scripts` và `res/assets/shaders` là mã mới viết cho dự án này.
