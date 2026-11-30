import time
import subprocess
import cv2
import numpy as np

# Cấu hình thông số luồng Video
WIDTH, HEIGHT = 1920, 1080
FPS = 30
RTSP_URL = "rtsp://localhost:8554/live/jetson_cam"

print(f"🚀 Bắt đầu giả lập luồng Camera Jetson IMX335 ({WIDTH}x{HEIGHT} @ {FPS}FPS)...")
print(f"📡 Đang đẩy luồng RTSP sang MediaMTX tại: {RTSP_URL}")

# Lệnh FFmpeg tối ưu cho MediaMTX
command = [
    'ffmpeg',
    '-y',
    '-f', 'rawvideo',
    '-vcodec', 'rawvideo',
    '-pix_fmt', 'bgr24',
    '-s', f'{WIDTH}x{HEIGHT}',
    '-r', str(FPS),
    '-i', '-',
    '-c:v', 'libx264',
    '-pix_fmt', 'yuv420p',
    '-preset', 'ultrafast',
    '-tune', 'zerolatency',
    '-profile:v', 'baseline',
    '-g', str(FPS),  # Keyframe mỗi 1 giây (30 frames)
    '-rtsp_transport', 'tcp',
    '-f', 'rtsp',
    RTSP_URL
]

# Khởi chạy tiến trình FFmpeg (không dùng shell=True để bảo mật và quản lý tiến trình tốt hơn)
process = subprocess.Popen(command, stdin=subprocess.PIPE)
frame_count = 0

try:
    while True:
        start_time = time.time()
        
        # 1. Tạo nền màu xanh Forest Green
        img = np.zeros((HEIGHT, WIDTH, 3), dtype=np.uint8)
        img[:] = (34, 139, 34)
        
        # 2. Vẽ các thông số OSD (On-Screen Display)
        timestamp = time.strftime("%Y-%m-%d %H:%M:%S")
        frame_count += 1
        
        cv2.putText(img, "JETSON IMX335 SIMULATOR - 1080p@30FPS", (50, 80), 
                    cv2.FONT_HERSHEY_SIMPLEX, 1.5, (255, 255, 255), 3)
        cv2.putText(img, f"TIME: {timestamp} | FRAME: {frame_count}", (50, 150), 
                    cv2.FONT_HERSHEY_SIMPLEX, 1.2, (0, 255, 255), 2)
        cv2.putText(img, "STATUS: STREAMING LIVE (HLS/RTSP)", (50, 220), 
                    cv2.FONT_HERSHEY_SIMPLEX, 1.2, (0, 255, 0), 2)

        # 3. Quả bóng chuyển động mô phỏng object tracking
        x_pos = int((frame_count * 10) % (WIDTH - 200)) + 100
        cv2.circle(img, (x_pos, 500), 50, (0, 0, 255), -1)

        # 4. Ghi frame vào FFmpeg Pipe
        try:
            if process.stdin:
                process.stdin.write(img.tobytes())
        except BrokenPipeError:
            print("⚠️ Lỗi ngắt kết nối luồng FFmpeg!")
            break

        # 5. Duy trì tốc độ 30 FPS
        elapsed = time.time() - start_time
        time.sleep(max(1.0 / FPS - elapsed, 0))

except KeyboardInterrupt:
    print("\n🛑 Đã dừng simulator.")
finally:
    if process.stdin:
        process.stdin.close()
    process.wait()
    cv2.destroyAllWindows()

# import cv2
# import numpy as np
# import time
# import subprocess

# # Thông số video
# width, height = 1920, 1080
# fps = 30
# rtsp_url = "rtsp://localhost:8554/live/jetson_cam"

# print(f"🚀 Bắt đầu giả lập luồng Camera Jetson IMX335 ({width}x{height} @ {fps}FPS)...")
# print(f"📡 Đang đẩy luồng sang MediaMTX tại: {rtsp_url}")

# # Lệnh FFmpeg đã tối ưu hóa cho MediaMTX
# command = [
#     'ffmpeg',
#     '-y',
#     '-f', 'rawvideo',
#     '-vcodec', 'rawvideo',
#     '-pix_fmt', 'bgr24',
#     '-s', f'{width}x{height}',
#     '-r', str(fps),
#     '-i', '-',
#     '-c:v', 'libx264',
#     '-pix_fmt', 'yuv420p',
#     '-preset', 'ultrafast',
#     '-tune', 'zerolatency',
#     '-profile:v', 'baseline',  # Bắt buộc để WebRTC Chrome render mượt
#     '-g', '30',                # Keyframe mỗi 1 giây (30 frames) giúp WebRTC bắt luồng tức thì
#     '-rtsp_transport', 'tcp',
#     '-f', 'rtsp',
#     rtsp_url
# ]

# # Khởi chạy tiến trình FFmpeg
# process = subprocess.Popen(command, stdin=subprocess.PIPE, shell=True)

# frame_count = 0

# try:
#     while True:
#         start_time = time.time()
        
#         # Tạo khung hình với nền màu xanh lá trà nông nghiệp
#         img = np.zeros((height, width, 3), np.uint8)
#         img[:] = (34, 139, 34)  # Màu xanh Forest Green
        
#         # Thêm thông tin OSD (On-Screen Display)
#         timestamp = time.strftime("%Y-%m-%d %H:%M:%S")
#         frame_count += 1
        
#         cv2.putText(img, f"JETSON IMX335 SIMULATOR - 1080p@30FPS", (50, 80), 
#                     cv2.FONT_HERSHEY_SIMPLEX, 1.5, (255, 255, 255), 3)
#         cv2.putText(img, f"TIME: {timestamp} | FRAME: {frame_count}", (50, 150), 
#                     cv2.FONT_HERSHEY_SIMPLEX, 1.2, (0, 255, 255), 2)
#         cv2.putText(img, f"STATUS: STREAMING LIVE (HLS)", (50, 220), 
#                     cv2.FONT_HERSHEY_SIMPLEX, 1.2, (0, 255, 0), 2)

#         # Hiển thị biểu tượng chuyển động giả lập
#         x_pos = int((frame_count * 10) % (width - 200)) + 100
#         cv2.circle(img, (x_pos, 500), 50, (0, 0, 255), -1)

#         # Ghi frame dữ liệu vào FFmpeg pipe
#         try:
#             process.stdin.write(img.tobytes())
#         except BrokenPipeError:
#             print("⚠️ Lỗi ngắt kết nối luồng FFmpeg!")
#             break

#         # Xử lý giữ nhịp 30 FPS
#         elapsed = time.time() - start_time
#         delay = max(1.0 / fps - elapsed, 0)
#         time.sleep(delay)

# except KeyboardInterrupt:
#     print("\n🛑 Đã dừng simulator.")
# finally:
#     if process.stdin:
#         process.stdin.close()
#     process.wait()
#     cv2.destroyAllWindows()