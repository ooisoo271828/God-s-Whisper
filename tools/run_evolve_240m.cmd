@echo off
cd /d "E:\VibeCoding\God's Whisper"
start "gw_evolve_240" /min cmd /c ""E:\VibeCoding\Godot_v4.7.1-stable_win64.exe\Godot_v4.7.1-stable_win64_console.exe" --headless --path "E:\VibeCoding\God's Whisper" --script res://tests/_evolve.gd -- --seed=271828 --months=240 --dump-events=data/evolve_dumps/evolve_271828_240m.json > _evo240_271828.log 2>&1"
