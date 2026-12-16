# 🍜 Food Street — Hệ thống đặt đồ ăn sáng

Hệ thống đặt đồ ăn sáng nội bộ với quản lý quỹ chung.

- **Backend**: Elixir / Phoenix 1.8 (API-only) + PostgreSQL
- **Frontend**: React + TypeScript (Vite)
- **Auth**: JWT (Guardian)

## Hai vai trò (actor)

| Vai trò | Chức năng |
|--------|-----------|
| **User** | Đăng nhập · Đặt đồ ăn · Xem số dư quỹ + lịch sử giao dịch · Hủy đơn chưa chốt |
| **Admin** | Tất cả của user + CRUD người dùng · CRUD thực đơn · Xem thống kê · Chốt đơn (từng đơn hoặc cả ngày) · Quản lý quỹ (nạp / điều chỉnh) |

> User **chỉ được tạo bởi admin** (không có đăng ký công khai).

## Mô hình nghiệp vụ quỹ

- Mỗi user có một **số dư** (`balance`) trong quỹ chung.
- Admin **nạp quỹ** (`deposit`) hoặc **điều chỉnh** (`adjust`, có thể âm) cho user.
- User **đặt đơn** trong ngày → đơn ở trạng thái `pending` (chưa trừ tiền).
- Admin **chốt đơn** (`confirm`) → trừ tiền từ số dư user, ghi `fund_transaction`,
  đổi trạng thái đơn sang `confirmed`. Toàn bộ chạy trong **transaction** (atomic).
- Mỗi thay đổi số dư đều ghi lại một dòng trong `fund_transactions` để truy vết.

### Quỹ lãi trên số dư âm (issue #12)

- Ai để **số dư âm** sẽ bị tính **lãi kép theo ngày** trên dư nợ (job chạy tự động
  hằng ngày, giờ VN). Gốc tính lãi = `|số dư âm| + nợ lãi hiện có`.
- Lãi ngày = `max(gốc × lãi_suất_ngày, sàn)`, **làm tròn lên** (VND là số nguyên).
  Mặc định **99%/năm** (≈ 0,2712%/ngày) + **sàn 150đ/ngày** — cấu hình ở
  `config :food_street, FoodStreet.Interest`, không hardcode.
- Lãi **không trộn vào `balance`** mà cộng vào `users.interest_debt` (quỹ lãi riêng)
  và ghi 1 dòng `interest_charges` để đối soát / chia cổ tức sau này.
- **Nạp tiền** (`deposit`) sẽ **trừ hết nợ lãi trước**, phần còn lại mới cộng vào số dư.

## Cơ sở dữ liệu

| Bảng | Mô tả |
|------|-------|
| `users` | name, email, password_hash, role, **balance**, **interest_debt** (nợ lãi), active |
| `menu_items` | name, description, price, available |
| `orders` | user_id, order_date, status, total_amount, note, confirmed_at |
| `order_items` | order_id, menu_item_id, item_name + unit_price (snapshot), quantity, subtotal |
| `fund_transactions` | user_id, amount, type (deposit/order/adjustment/split), balance_after, order_id, created_by_id |
| `interest_charges` | user_id, amount (lãi/ngày), base_amount, interest_debt_after, charged_on — sổ cái **quỹ lãi** |

---

## Chạy dự án

### Dùng Neon Postgres

Từ thư mục gốc, chạy `neon deploy` để lấy `DATABASE_URL` và
`DATABASE_URL_UNPOOLED` vào `.env.local` (hoặc `.env` nếu đã
có). Không commit hai file này. Cài dependencies bằng `npm ci`,
`npm --prefix frontend ci` và `(cd backend && mix deps.get)`.

```bash
npm run migrate:neon                         # Ecto dùng kết nối trực tiếp
npm run build
RUN_ORDER_SCHEDULER=false npm run start:backend # Phoenix, cổng 4003
# Terminal khác
npm start                                   # frontend đã build, cổng 4173
```

Phoenix dùng Ecto/Postgrex qua kết nối Neon pooled và TLS. Dữ liệu từ DB cũ
không tự chuyển sang Neon. Khi kiểm tra nhánh production, tắt scheduler như
lệnh trên và không chạy seed mẫu.

`neon deploy` chỉ cấu hình dịch vụ Neon. Khi triển khai app lên VPS, đưa các
biến Neon cùng `SECRET_KEY_BASE` và `GUARDIAN_SECRET_KEY` vào môi trường của
Phoenix. Với Docker Compose, thêm chúng vào `.env` trên VPS.

### Thông báo Chrome qua Firebase

Food Street gửi thêm thông báo Chrome cho các luồng đang gửi Panchat. Chỉ
tài khoản đang hoạt động và đã bật thông báo trên trình duyệt mới nhận.
Thông báo cũ không được gửi lại. Tính năng dùng cùng một Firebase project
cho cả hai bên.

| Sự kiện | Ai nhận |
|---|---|
| Mở, chốt, mở lại, huỷ hoặc xoá đợt · báo số dư hằng ngày · phản hồi chung của nhà bán | Mọi tài khoản đã bật thông báo |
| Hết món · được chọn đi lấy đồ · nhà bán báo đã sẵn hàng | Người đặt đúng món hoặc người được chọn đi lấy |
| Yêu cầu thanh toán của nhà bán | Admin |
| Chia tiền mua ngoài | Người có giao dịch chia tiền |

Bấm thông báo để mở đợt đặt món, quỹ cá nhân hoặc trang quản lý đợt. Tin của
nhà bán không trỏ sang Panchat vì có thể Chrome nhận tin trước khi Panchat gửi được.
Thông báo Chrome không hiện số tiền, danh sách người hay nội dung tin nhà bán.
Đóng tab vẫn nhận thông báo. Đăng xuất hoặc đổi tài khoản sẽ tắt thông báo
của tài khoản cũ trên trình duyệt đó. Tài khoản mới có thể tự bật lại.
Các tin theo lịch vẫn tuân theo cấu hình scheduler hiện tại.
Firebase được thử trước. Nếu Firebase chậm, Panchat vẫn gửi sau tối đa 1,5
giây chờ. Lỗi Panchat không chặn Chrome, và việc chạy lại webhook hoặc job
báo số dư không gửi lại cùng thông báo Chrome.

| Nơi cấu hình | Biến môi trường | Giá trị |
|---|---|---|
| Render → Environment | `FCM_SERVICE_ACCOUNT_JSON` | Toàn bộ JSON của service account có quyền gửi FCM. Đây là secret, chỉ đặt trên Render. |
| Vercel → Environment Variables → Production | `VITE_FIREBASE_CONFIG` | JSON cấu hình công khai của Firebase Web App, gồm ít nhất `apiKey`, `appId`, `messagingSenderId`, `projectId`. Dán JSON, không dán dòng `const firebaseConfig = …`. |
| Vercel → Environment Variables → Production | `VITE_FIREBASE_VAPID_KEY` | Public key trong Firebase → Project settings → Cloud Messaging → Web Push certificates. |

Bật Firebase Cloud Messaging API (HTTP v1) và FCM Registration API nếu chưa bật.
Đừng đặt service-account JSON hoặc private key vào biến `VITE_*` hay commit
chúng lên Git. [Hướng dẫn Firebase Web](https://firebase.google.com/docs/cloud-messaging/js/client) · [Quyền gửi HTTP v1](https://firebase.google.com/docs/cloud-messaging/auth-server)

Sau khi đặt biến, deploy lại Render và Vercel từ cùng bản code. Render chạy
migration tạo bảng đăng ký và chống gửi trùng lúc khởi động. Trong Chrome, đăng nhập,
vào trang **Đặt theo đợt**, bấm **Bật thông báo Chrome** rồi chọn **Allow**.
Mở một đợt thử từ trang admin và kiểm tra thông báo cả khi đang xem app lẫn
khi đã đóng tab. Để ngừng nhận trên trình duyệt đó, bấm **Tắt thông báo Chrome**.

### Yêu cầu
- Elixir 1.18+, Erlang/OTP 27
- Node 24.x (từ 24.12.0)
- PostgreSQL đang chạy

### 1. Backend (cổng 4003)

```bash
cd backend
mix deps.get
mix ecto.setup        # tạo DB + migrate + seed dữ liệu mẫu
mix phx.server
```

> Cấu hình DB ở `config/dev.exs` (mặc định user `pancake`, không mật khẩu, localhost).
> Sửa `username`/`password` cho phù hợp môi trường của bạn.

#### Hoặc chạy backend bằng Docker (dev)

Không cần cài Elixir/Postgres trên máy — chỉ cần Docker:

```bash
cd backend
docker compose up        # build + chạy Postgres + Phoenix (tự migrate & seed)
# chạy nền: docker compose up -d
docker compose down      # dừng
docker compose down -v   # dừng + xóa toàn bộ dữ liệu DB
```

- Backend: http://localhost:4003 — có **code reload** (source được mount qua volume).
- Postgres trong container map ra cổng **5433** ở host (tránh đụng Postgres local 5432).
- `_build`/`deps` để trong volume riêng nên không xung đột với bản biên dịch trên máy host.

### 2. Frontend (cổng 5173)

```bash
cd frontend
npm install
npm run dev
```

Mở http://localhost:5173

### Tài khoản demo (tạo bởi seed)

Đăng nhập bằng **tên đăng nhập** (hoặc email). Người dùng có thể tự đổi tên
hiển thị và mật khẩu trong mục **Tài khoản** (bấm tên ở góc phải header).

| Vai trò | Tên đăng nhập | Mật khẩu |
|--------|----------------|----------|
| Admin | `admin` | `admin123` |
| User | `an` | `user123` |
| User | `binh` | `user123` |
| User | `cuong` | `user123` |

---

## API tóm tắt

Base URL: `http://localhost:4003/api`

### Công khai
- `POST /login` → `{ token, user }`
- `GET /health`

### Cần đăng nhập (header `Authorization: Bearer <token>`)
- `GET /me`
- `PUT /profile` (đổi tên hiển thị) · `PUT /password` (đổi mật khẩu)
- `GET /menu`
- `GET /orders` · `POST /orders` · `DELETE /orders/:id`
- `GET /fund/balance` · `GET /fund/transactions`

### Admin (`/api/admin`, yêu cầu role admin)
- `GET|POST|PUT|DELETE /users` (CRUD)
- `GET|POST|PUT|DELETE /menu` (CRUD thực đơn)
- `GET /orders?date=&status=`
- `POST /orders/:id/confirm` · `POST /orders/confirm_date` (chốt cả ngày)
- Đợt đặt nhóm: `GET|POST|PUT|DELETE /group_orders` · `POST /group_orders/:id/close`
  (khi tạo đợt chọn `runner_count` → lúc chốt tự bốc ngẫu nhiên người đi lấy đồ + mention Panchat)
- `GET /stats?date=` · `GET /stats/revenue?from=&to=`
- `GET /fund/transactions` · `POST /fund/deposit` · `POST /fund/adjust`
  (nạp tiền tự **trừ hết nợ lãi trước**, phần còn lại mới vào số dư)
- Quỹ lãi trên số dư âm: `GET /interest/fund` (tổng quan) · `GET /interest/charges`
  (lịch sử) · `POST /interest/run` (chạy tính lãi thủ công)

---

## Cấu trúc

```
food_street/
├── backend/                    # Phoenix API
│   ├── lib/food_street/         # Contexts: Accounts, Catalog, Ordering, Fund, Stats
│   │   ├── accounts/ catalog/ ordering/ fund/   # Schemas
│   │   └── guardian.ex          # JWT
│   ├── lib/food_street_web/
│   │   ├── controllers/         # + controllers/admin/
│   │   ├── auth/                # Pipeline + ErrorHandler
│   │   ├── plugs/               # RequireAdmin
│   │   └── router.ex
│   └── priv/repo/               # migrations + seeds.exs
└── frontend/                   # React + TS
    └── src/
        ├── api.ts               # API client + types + helpers
        ├── auth.tsx             # AuthContext
        ├── components.tsx       # Header, Modal, badges
        └── pages/               # Login, UserDashboard, AdminDashboard
```

## Ghi chú bảo mật (cho production)
- Đổi `secret_key` của Guardian trong `config/config.exs` (dùng biến môi trường).
- Thêm rate-limit cho `/login`.
- Mật khẩu băm bằng bcrypt; số tiền dùng `decimal` để tránh sai số.
