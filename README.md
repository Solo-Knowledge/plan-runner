# plan-runner

Chạy một plan của [superpowers](https://github.com/obra/superpowers) không cần người trông trên GitHub Actions, rồi mở pull request khi plan dừng. Repo này chứa logic dùng chung; repo muốn chạy plan chỉ cần một workflow gọi khoảng 50 dòng.

Mỗi lượt chạy gồm tối đa 4 vòng, mỗi vòng khoảng 5,5 giờ. Trong một vòng, Claude thực thi plan bằng `superpowers:subagent-driven-development`; hết giờ mà plan chưa xong thì tiến độ được lưu vào ledger trên branch và vòng kế tiếp làm tiếp.

## Cấu trúc

```
.github/workflows/
  execute-plan.yml     reusable workflow mà repo khác gọi: xâu chuỗi 4 vòng
  iteration.yml        một vòng: checkout → setup của repo gọi → prepare → Claude → finish
  ci.yml               test, shellcheck, actionlint cho repo này
actions/
  prepare/action.yml   checkout branch, khôi phục ledger, dựng prompt và claude_args (scripts/pre.sh)
  finish/action.yml    checkpoint ledger, push, quyết định trạng thái, tạo/cập nhật PR (scripts/post.sh)
scripts/               logic bằng bash; sdd-ledger.sh cũng dùng được trên máy
config/                prompt mặc định, settings.json (quyền deny của Claude), status-schema.json
tests/                 test của scripts (bash tests/run.sh)
fixtures/smoke-plan.md plan hai task để chạy thử
examples/              file mẫu để copy vào repo gọi
```

`iteration.yml` gọi hai action bằng `$/actions/...` và `execute-plan.yml` gọi `iteration.yml` bằng `$/.github/workflows/...`. Cú pháp `$/` luôn trỏ về repo này, tại đúng commit đang chạy, kể cả khi workflow được repo khác gọi. Nhờ vậy scripts và config nằm ngoài working tree của repo gọi, Claude không sửa được chúng, và các bước bên trong không phải viết cứng `@v1`. actionlint 1.7.12 chưa biết cú pháp này nên `ci.yml` bỏ qua đúng hai thông báo đó.

## Thiết lập repo `plan-runner` (một lần)

Repo private: vào **Settings → Actions → General → Access** và chọn cho phép các repo trong organization dùng action và workflow của repo này.

Phát hành: gắn tag `vX.Y.Z` rồi dời tag `v1` về cùng commit, để repo gọi dùng `@v1`:

```bash
git tag v1.0.0 && git tag -f v1 && git push origin v1.0.0 && git push -f origin v1
```

## Dùng trong một repo khác

1. Copy [examples/.github/workflows/execute-plan.yml](examples/.github/workflows/execute-plan.yml) vào `.github/workflows/` của repo đó.
2. Nếu repo cần toolchain (JDK, Node, ...), copy [examples/.github/actions/plan-runner-setup/action.yml](examples/.github/actions/plan-runner-setup/action.yml) vào `.github/actions/plan-runner-setup/` rồi sửa các bước cho phù hợp. Không có file này thì bước setup được bỏ qua.
3. Thêm `.superpowers/` vào `.gitignore`.
4. Tạo secrets ở Settings → Secrets and variables → Actions (hoặc ở mức organization):
   - Một trong hai: `CLAUDE_CODE_OAUTH_TOKEN` (dùng gói đăng ký, một vòng có thể bị ngắt khi chạm hạn mức) hoặc `ANTHROPIC_API_KEY` (trả theo token).
   - `PLAN_RUNNER_TOKEN`: PAT fine-grained có quyền Contents, Pull requests và Workflows ở mức read/write trên repo đó. Quyền Workflows là bắt buộc để push được commit sửa `.github/workflows/`.
   - Tuỳ chọn: `CONTEXT7_API_KEY`.

   Workflow mẫu dùng `secrets: inherit`. Cách này chỉ hoạt động khi repo gọi cùng organization với `plan-runner`; khác organization thì truyền từng secret.

Các rule trong `.claude/rules/` của repo gọi được Claude Code tự nạp từ working tree, không cần cấu hình thêm.

### Định dạng plan

- Mỗi task là một heading `### Task N: ...`; số heading là tổng số task.
- Heading `# ...` đầu tiên, bỏ hậu tố ` Implementation Plan`, là tiêu đề PR.
- Plan phải có sẵn trên `base` (hoặc trên `branch` nếu branch đã tồn tại).

## Chạy

```bash
gh workflow run execute-plan.yml -f plan=docs/superpowers/plans/<file>.md -f branch=<branch>
```

| Input | Mặc định | Ý nghĩa |
| --- | --- | --- |
| `plan` | | Đường dẫn plan |
| `branch` | | Branch làm việc; tạo từ `base` nếu chưa có |
| `base` | `main` | Branch đích của PR |
| `max_iterations` | `4` | Số vòng tối đa, từ 1 đến 4 |
| `stop_after_minutes` | `270` | Sau mốc này Claude không nhận task mới; phải nhỏ hơn 330 |
| `model` | `claude-sonnet-5-5` | Model của Claude |
| `protected_branch` | `main` | Branch không bao giờ được làm việc trên đó |
| `prompt_file` | | Prompt riêng trong repo gọi (đọc từ branch làm việc); trống thì dùng [config/prompt.md](config/prompt.md) |

Prompt riêng có thể dùng `${PLAN}`, `${BRANCH}`, `${STOP_AFTER_EPOCH}` và `${STOP_AFTER_UTC}`. Final answer của Claude vẫn phải theo [config/status-schema.json](config/status-schema.json).

| Trạng thái | Ý nghĩa |
| --- | --- |
| `done` | Xong mọi task; PR sẵn sàng review |
| `continue` | Vòng này xong ít nhất một task, còn task nữa; chạy vòng kế tiếp |
| `stopped:blocked` | Claude báo bị chặn; PR nháp ghi lý do |
| `stopped:no-progress` | Vòng này không xong thêm task nào; PR nháp |
| `stopped:cap` | Hết `max_iterations` mà plan chưa xong; PR nháp |
| `stopped:error` | Bước chuẩn bị hoặc bước push hỏng; PR nháp nếu tạo được |

**Làm tiếp:** chạy lại workflow với cùng `branch`; tiến độ nằm trong ledger `.superpowers/ledger/<plan>/` trên branch.

**Chuyển giữa máy và CI:** đứng trong repo đang làm, trước khi đẩy lên CI chạy `bash <đường dẫn plan-runner>/scripts/sdd-ledger.sh export <plan>` rồi commit và push. Khi kéo về máy, chạy lệnh tương tự với `import <plan>`.

**Chạy thử:** copy [fixtures/smoke-plan.md](fixtures/smoke-plan.md) vào repo gọi, push lên `main`, rồi chạy workflow với `max_iterations=1`.

## Phát triển

```bash
bash tests/run.sh
docker run --rm -v "$PWD:/mnt" -w /mnt koalaman/shellcheck:v0.12.0 scripts/*.sh tests/*.sh tests/fake-gh
```
