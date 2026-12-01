# ARCHITECTURE_REVIEW.md - Skin Tone Rendering Pipeline

**Trạng thái hiện tại:**
*   **Code:** Đã có cấu trúc `SkinToneRender.swift` với logic cốt lõi (mask generation, correction formula) và đã được tối ưu về phạm vi (hàm helper được đặt bên trong struct).
*   **Dữ liệu:** `FilmLooks.swift` đã được xác định là nơi cần tích hợp `SkinToneRender.SkinToneSpec?` vào các `FilmStock`.
*   **Vấn đề:** Chưa thực hiện được việc **gắn `skinSpec`** vào các `FilmStock` do lỗi match `oldText` khi dùng `edit`.

**Quyết định Kiến trúc (Theo SKIN_TONE_RENDERING_DESIGN.md):**
1.  **Vị trí Pipeline:** Sau `SceneNormalizer` (Stage 1) và trước `FilmFinisher` (Stage 4).
2.  **Công thức:** $C_{out} = C_{film} + M_{skin} \cdot W_{skin} \cdot \Delta C_{skin}$.
3.  **Metal Kernel:** Cần thiết để đạt hiệu năng thực tế trên thiết bị di động bằng cách thực hiện toàn bộ pipeline trong **một pass duy nhất** trên GPU, thay vì chuỗi CI Filters.
4.  **Cấu hình:** Kernel Metal là **chung**, nhưng nó nhận các **tham số (uniforms)** khác nhau cho từng stock (ví dụ: Daybreak vs Gold200).

**✅ Checklist Task để hoàn thiện (Dùng cho Agent khác):**
1.  **Wire `skinSpec`**: Tìm tất cả các `FilmStock` trong `FilmLooks.swift` (bao gồm `FilmLooks2026.looks`) và gán `spec` tương ứng từ `FilmLooks2026.stocks`.
2.  **Implement Metal**: Tạo `SkinToneRender.metal` với kernel `skinToneRender` và định nghĩa `SkinToneSpec` trong Metal.
3.  **Build Setup**: Cập nhật `Package.swift`/Xcode để compile `SkinToneRender.metal`.
4.  **Integrate**: Cập nhật `Developer.swift` để gọi `SkinToneRender.process()` sau khi stock LUT được áp dụng.
5.  **Validate**: Xây dựng **test harness** bằng cách render các skin patch (từ `bench-out/look-review/20191201_NIK1145`) và đo $\Delta E$ so với các ảnh tham chiếu trong thư mục `Fixtures`.

**⚠️ Lưu ý quan trọng:**
*   Các giá trị `SkinToneSpec` trong `FilmLooks.swift` là **provisional** và cần được **tune bằng golden set** (bước 3 trong Design Doc).
*   Việc **revert** code là khả thi, nhưng việc **implement đúng kiến trúc** là quan trọng hơn.

---

*End of Architecture Review.*