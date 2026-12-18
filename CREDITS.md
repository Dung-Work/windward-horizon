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

## Code & đồ hoạ ngoài
- **OpenGrass 0.3.0** — javimosch, https://github.com/javimosch/opengrass — **MIT**.
  Sao chép vào `res/addons/open_grass/` (giữ nguyên `LICENSE`, `README.md`). Dùng cho cỏ đảo chính qua `res/scripts/IslandGrass.gd`. `open_grass_3d.gd` có sửa nhỏ để tránh cấp phát mảng mỗi frame (`_push_bodies`, `_set_use_horizon`).
- **boujie_water_shader** — Chrisknyfe, https://github.com/Chrisknyfe/boujie_water_shader — **MIT**.
  Dùng texture `foam_2.png` (đổi tên `res/assets/shaders/foam_detail.png`) và ý tưởng lớp bọt chi tiết trong `ocean_wave.gdshader`.
- **Sky3D** — TokisanGames, https://github.com/TokisanGames/Sky3D — **MIT**.
  Dùng `noiseClouds.png` (đổi tên `res/assets/shaders/sky_cumulus_noise.png`) và công thức mây cumulus rút gọn trong `sky_clouds.gdshader`.
- Các script/shader còn lại trong `res/scripts` và `res/assets/shaders` là mã của dự án này.
