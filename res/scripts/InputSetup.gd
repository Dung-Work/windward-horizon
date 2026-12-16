#!/usr/bin/env gdscript
# InputSetup.gd - Tự động cấu hình Input Map cho game lái máy bay arcade
# Run: Tools → Build → Init or restart Godot to apply

extends Node

func _ready():
    # Thêm các action Input Map với phím tắt mặc định
    # Pitch controls
    InputMap.add_action_mapping("pitch_up", "ui_up")
    InputMap.add_action_mapping("pitch_down", "ui_down")

    # Roll controls
    InputMap.add_action_mapping("roll_left", "ui_left")
    InputMap.add_action_mapping("roll_right", "ui_right")

    # Yaw controls
    InputMap.add_action_mapping("yaw_left", "q")
    InputMap.add_action_mapping("yaw_right", "e")

    # Throttle/Boost
    InputMap.add_action_mapping("boost", "shift")

    # AirBrake
    InputMap.add_action_mapping("air_brake", "space")
    # Thêm Ctrl làm tùy chọn phụ
    if not InputMap.has_key_mapping("air_brake_ctrl"):
        InputMap.add_action_mapping("air_brake_ctrl", "ctrl")

    # QuickSwap
    InputMap.add_action_mapping("quick_swap", "tab")

    # Print confirmation
    print("✅ Input Map đã được cấu hình tự động!")
    print("   Actions available:")
    print("   - pitch_up (W/Up)")
    print("   - pitch_down (S/Down)")
    print("   - roll_left (A/Left)")
    print("   - roll_right (D/Right)")
    print("   - yaw_left (Q)")
    print("   - yaw_right (E)")
    print("   - boost (Shift)")
    print("   - air_brake (Space)")
    print("   - air_brake (Ctrl - backup)")
    print("   - quick_swap (Tab)")

# Hàm để chạy một lần từ editor tools hoặc startup
func setup_all():
    _ready()