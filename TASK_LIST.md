# TASK_LIST.md - Skin Tone Rendering Implementation (Priority Order)

**Goal:** Integrate skin tone rendering pipeline into the 2026 film looks for testability.

**Prerequisites:** `SkinToneRender.swift` (with helper functions moved inside struct) is stable and compiles.

**✅ PRIORITY 1: Data Wiring (FilmLooks.swift)**
- **Task:** Cập nhật `FilmLooks.swift` để thêm trường `skinSpec: SkinToneRender.SkinToneSpec?` vào tất cả các `FilmStock` (trong `FilmLooks2026.looks`).
- **Action:** Cần xác định và thay thế khối định nghĩa `spec` cũ bằng block `spec` mới (dựa trên tài liệu thiết kế).

**✅ PRIORITY 2: Metal Implementation**
- **Task:** Tạo file `Sources/RawCore/SkinToneRender.metal`.
- **Action:** Implement compute kernel `skinToneRender` nhận `SkinToneSpec` qua uniform, thực hiện toàn bộ logic Lab/Hue/Chroma/Luma trong một pass.

**✅ PRIORITY 3: Build Setup**
- **Task:** Cập nhật `Package.swift` và cấu hình Xcode để compile `SkinToneRender.metal`.

**✅ PRIORITY 4: Pipeline Integration (Swift)**
- **Task:** Sửa `Developer.swift` để gọi `SkinToneRender.process()` sau khi stock LUT được áp dụng, và ghi log quyết định vào recipe.
- **Task:** Hoàn thiện các stub CI filter trong `SkinToneRender.swift` (ví dụ: `linearToHSL`, `linearToLab`) bằng cách gọi Metal kernel/hàm tương đương.

**✅ PRIORITY 5: Validation & Tuning**
- **Task:** Xây dựng **test harness** bằng cách sử dụng các ảnh skin patch từ `bench-out/look-review/20191201_NIK1145/` và các file fixture.
- **Task:** So sánh kết quả với ảnh tham chiếu và **tune các tham số** (`targetHueDeg`, `warmthBiasDeg`, `rolloffStartL`, v.v.) dựa trên bộ **golden set** (20-30 mẫu da thật).

**➡️ NEXT IMMEDIATE ACTION:** Bắt đầu với **PRIORITY 1** (Wire `skinSpec` vào `FilmLooks.swift`).
