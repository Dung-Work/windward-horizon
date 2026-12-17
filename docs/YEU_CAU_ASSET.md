# Những thứ cần bạn cung cấp

## Quy chuẩn model
- File `.glb`, 1 đơn vị = 1 m, Y hướng lên, mặt trước quay về -Z, gốc toạ độ ở giữa đáy, đã Apply Transform.
- Tên file: `r07_<mã>_<tên_không_dấu>.glb`, ví dụ `r07_02a_cay_la_kim_1.glb`. Đặt vào `res/assets/models/world/r07/`.
- Tối đa 2 material mỗi model, texture 1024 (vật lớn 2048). Cùng khu nên dùng chung texture atlas.
- Va chạm: thêm mesh đơn giản có đuôi tên `-colonly`.
- Số tam giác là mức trần cho bản chi tiết nhất; Godot tự tạo LOD khi import.

## Đợt 1: khu 7, Rừng Lá Kim và Hầm Mỏ
| Mã | Model | Kích thước (m) | Tam giác |
|---|---|---|---|
| 01 | Tầng đất hố mỏ (1 cung 30°, ghép vòng) | 120×40×60 | 6k |
| 02a | Cây lá kim bạc, 3 biến thể | cao 70/100/130 | 4k |
| 04 | Xác máy móc phủ rêu, 3 biến thể | 12×5×10 | 5k |
| 06 | Chòi đá rêu, 2 biến thể | 8×9×8 | 4k |
| 07 | Tháp gỗ + chuông đá | 6×28×6 | 5k |
| 08 | Đoạn cửa hầm thép | 28×24×20 | 3k |
| 09 | Băng chuyền quặng (đoạn lặp) | 50×8×6 | 3k |
| 10 | Vòm rễ cổ thụ, 2 biến thể | 45×30×10 | 6k |
| 12 | Cầu treo gỗ rêu (đoạn lặp) | 20×4×4 | 2k |
| 13 | Cần cẩu xúc quặng hỏng | 30×65×20 | 8k |
| 16 | Sân đáp ván sắt | 210×6×30 | 5k |
| 17 | Trạm kính vỡ mái | 30×14×30 | 8k |
| 18 | Cột thép nghiêng | 4×30×4 | 1k |
| 19 | Xe tải mỏ đóng rêu | 12×6×6 | 5k |
| 21 | Cụm nấm trên thân cây | 6×4×6 | 2k |
| 30 | Tháp quan sát rừng | 10×45×10 | 5k |
| 31 | Tượng đá mặt nạ rêu | 10×18×8 | 5k |
| 32 | Cửa hangar ngầm kéo nửa | 36×14×6 | 3k |

Nên làm thử trước: 02a, 10, 13. Đường hầm, rải cây, sương, hồ, thác, bào tử, đèn: mình làm bằng code.

## Texture địa hình (lặp liền mạch, 2048, gồm albedo, normal, roughness)
Đất đỏ, đá vách mỏ, rêu, thảm lá kim, sỏi đường băng.

## Bầu trời (tuỳ chọn)
4 ảnh panorama HDR 4096×2048, không có mặt đất: ngày, hoàng hôn, đêm sao, u ám.

## Âm thanh (.ogg; bản lặp phải liền mạch)
| File | Nội dung |
|---|---|
| weather/rain.ogg | Mưa to, lặp 20–60 s |
| weather/wind.ogg | Gió mạnh ngoài trời, lặp |
| weather/thunder.ogg | Một tiếng sấm 4–8 s |
| rain_cockpit.ogg | Mưa đập kính buồng lái, lặp |
| forest_day.ogg, forest_night.ogg | Nền rừng, lặp |
| waterfall.ogg | Thác nước, lặp |
| cave_wind.ogg | Gió trong hầm, lặp |
| touchdown.ogg, splash.ogg, crash.ogg | Tiếng đơn |
| music_day.ogg, music_night.ogg | Nhạc nền, không bắt buộc |

Ba file trong `weather/` hiện có bản `.wav` tạm do máy tạo; chép bản `.ogg` cùng tên vào là game tự dùng. Các file còn lại đặt trong `res/assets/audio/`, mình sẽ nối vào sau khi có.

## Tài liệu còn thiếu
Mô tả 32 vật thể của khu 1–6 (mình mới có khu 7–10).
