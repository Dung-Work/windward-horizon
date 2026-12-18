@echo off
rem So sanh renderer tren Windows. Chay: tools\test_renderers.bat "C:\duong\dan\godot.exe"
rem Moi lan chay se mo game, ban xem FPS (F3) roi thoat de chay tiep.
setlocal
set "GAME=%~dp0.."
set "GODOT=%~1"
if "%GODOT%"=="" set "GODOT=godot"

echo === Kiem tra Vulkan implicit layers (OBS / Steam / NVIDIA / Medal) ===
reg query "HKLM\SOFTWARE\Khronos\Vulkan\ImplicitLayers" 2>nul
reg query "HKCU\SOFTWARE\Khronos\Vulkan\ImplicitLayers" 2>nul

echo.
echo [1/5] Direct3D 12 + Forward+ (mac dinh)
"%GODOT%" --path "%GAME%" --rendering-driver d3d12 --rendering-method forward_plus
echo [2/5] Vulkan + Forward+
"%GODOT%" --path "%GAME%" --rendering-driver vulkan --rendering-method forward_plus
echo [3/5] Direct3D 12 + Mobile
"%GODOT%" --path "%GAME%" --rendering-driver d3d12 --rendering-method mobile
echo [4/5] Vulkan + Mobile
"%GODOT%" --path "%GAME%" --rendering-driver vulkan --rendering-method mobile
echo [5/5] Compatibility (OpenGL)
"%GODOT%" --path "%GAME%" --rendering-driver opengl3 --rendering-method gl_compatibility
echo Xong. Ghi lai FPS va do khung hinh cua tung che do.
pause
