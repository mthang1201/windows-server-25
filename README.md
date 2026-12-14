# Windows Server 2025 Standard với Packer

Pipeline cài Windows Server 2025 Standard x64 Desktop Experience, cập nhật qua Windows Update và đóng gói đĩa QCOW2 đã chạy Sysprep. Cấu hình mặc định dùng QEMU TCG với 4 vCPU, 6 GiB RAM và đĩa 80 GiB dạng sparse. VM dùng firmware BIOS, đĩa IDE và card mạng Intel E1000 để Windows Setup sử dụng driver có sẵn.

## Chuẩn bị ISO và công cụ

Đặt ISO Windows Server 2025 x64 en-US Volume License chứa bản **Windows Server 2025 Standard (Desktop Experience)** tại:

```text
windows-server-25/
├── iso/
│   └── windows-server-2025-standard-x64.iso
├── scripts/
├── windows-server-2025.pkr.hcl
└── output/                         # Sinh ra sau khi build
```

Answer file chọn đúng tên bản Windows trong WIM và dùng khóa KMS client công khai của Microsoft. Cấu hình này dành cho ISO Volume License. Kích hoạt Windows theo hạ tầng cấp phép của bạn khi triển khai VM. Nếu tên ISO thay đổi, đặt biến `ISO_PATH` khi build. [Khóa KMS client của Microsoft](https://learn.microsoft.com/en-us/windows-server/get-started/kms-client-activation-keys)

Trên macOS, cài các công cụ bằng Homebrew:

```bash
brew install qemu xorriso sleuthkit
brew install hashicorp/tap/packer
packer version
qemu-system-x86_64 --version
```

Trên Linux, cài Packer, QEMU x86, `qemu-img`, `xorriso`, Sleuth Kit, OpenSSL và Perl `shasum` từ gói phù hợp với distro. Máy build cần kết nối tới kho plugin và VM cần truy cập Windows Update. Dành đủ dung lượng cho ISO, đĩa trong lúc build và bản RAW sparse dùng để kiểm tra Sysprep. [Hướng dẫn cài Packer](https://developer.hashicorp.com/packer/install)

## Build

Chạy từ thư mục dự án. Dùng SHA-256 do nguồn cung cấp ISO công bố.

```bash
ISO_SHA256='<64 ký tự hex>' ./scripts/build.sh
```

Trên Apple Silicon, QEMU TCG giả lập CPU x86_64. Cài Windows, quét và áp dụng bản vá có thể mất nhiều giờ. Khi cần xem console để chẩn đoán, kết nối VNC tới địa chỉ loopback mà Packer in ra lúc khởi động VM. Có thể điều chỉnh tài nguyên bằng `PKR_VAR_cpus` và `PKR_VAR_memory_mb`. Trên Linux x86_64 có quyền truy cập `/dev/kvm`, thêm `PKR_VAR_accelerator=kvm` để dùng QEMU với tăng tốc KVM.

Pipeline kiểm tra Windows build tối thiểu **26100.34034** tương ứng **KB5143580** và .NET Framework **KB5137282**, rồi quét lại để xác nhận không còn bản cập nhật phần mềm khuyến nghị nào đang chờ hoặc yêu cầu reboot. Windows Update áp dụng các bản thích hợp tại thời điểm build, gồm cả bản thay thế phát hành sau tháng 12/2026. Nếu Microsoft đã thay KB .NET gốc bằng KB khác, đối chiếu quan hệ supersedence trên Microsoft Update Catalog rồi truyền KB thay thế qua `PKR_VAR_dotnet_superseding_kb`. .NET Framework 3.5 được cập nhật nếu đã bật trong Windows. [Bản vá Windows tháng 12](https://support.microsoft.com/en-us/servicing/os/windows-server/2026/12/kb5143580-windows-server-2025-security-update) · [Bản vá .NET Framework tháng 12](https://learn.microsoft.com/en-us/dotnet/framework/release-notes/2026/12-08-december-cumulative-update)

Sau khi dọn quyền truy cập tạm dùng cho build, pipeline chạy `Sysprep.exe /generalize /oobe /shutdown /quiet`. Script chỉ xuất artifact khi Windows đã tắt, đĩa QCOW2 vượt qua kiểm tra và trạng thái đọc trực tiếp từ đĩa là `IMAGE_STATE_GENERALIZE_RESEAL_TO_OOBE`. Mỗi lần build thành công tạo một thư mục riêng trong `output/` gồm QCOW2, `patch-report.json`, `setup-state.ini` và `SHA256SUMS`. [Trạng thái Windows Setup](https://learn.microsoft.com/en-us/windows-hardware/manufacture/desktop/windows-setup-states?view=windows-11)

## Nghiệm thu Machine SID

Tạo hai VM từ hai bản sao độc lập của QCOW2. Dùng firmware BIOS và bộ điều khiển đĩa IDE cho lần thử, tháo ISO cài đặt và hoàn tất OOBE trên từng VM. Chạy PowerShell với quyền Administrator trên mỗi VM:

```powershell
$admin = Get-LocalUser | Where-Object { $_.SID.Value -match '-500$' }
$admin.SID.AccountDomainSid.Value
```

Hai giá trị phải khác nhau và mỗi giá trị phải khác `pre_sysprep_machine_sid` trong báo cáo build. Giữ QCOW2 gốc ở trạng thái đã tắt để dùng tạo VM. [Cơ chế tạo SID sau Sysprep](https://learn.microsoft.com/en-us/windows-hardware/manufacture/desktop/sysprep--generalize--a-windows-installation?view=windows-11)
