// SPDX-License-Identifier: GPL-2.0-or-later
// Plain key=value settings file for the sound package. No audio device is needed to read,
// write or locate the settings; all paths are passed in by the caller.
package sound

import "core:os"
import "core:path/filepath"
import "core:strconv"
import "core:strings"
import "src:lib/savefile"
import sdl "vendor:sdl3"

SETTINGS_FILE_NAME :: "settings.txt"

// The file also keeps the panel palette's name, and the Level drawer's game folder and engine,
// which belong to this computer rather than to a scene: one settings file serves the whole app.
// The longest file path odinray keeps; a longer one is refused rather than cut short.
PATH_CAP :: 1024

Settings :: struct {
	enabled: bool,
	palette: [16]u8,   // panel look key; empty means the default
	palette_len: int,
	game_folder: [PATH_CAP]u8,
	game_folder_len: int,
	core_folders: [CORE_FOLDERS_MAX]Core_Folder,   // where each game is, by its core's code
	engine: [PATH_CAP]u8,
	engine_len: int,
	drawer_folded, tray_folded, shelf_folded: bool,   // panels folded away to give the picture room
	export_folders: [len(EXPORT_FOLDER_KEYS)][PATH_CAP]u8,   // pictures, odinray; "" (length 0): beside the scene file
	export_folder_lens: [len(EXPORT_FOLDER_KEYS)]int,
	things_tree: bool,       // the Things shelf shows each thing's material and pictures under it
	show_speed: bool,        // the box with how long the picture takes
	autosave_minutes: int,   // one of AUTOSAVE_MINUTES; 0 is off
	render_quality: int,     // in RENDER_QUALITY_KEYS
	render_size:    int,     // in RENDER_SIZE_KEYS
	library_folders: [LIBRARY_FOLDERS_MAX][PATH_CAP]u8,   // searched by the Library drawer, with the odinray folder
	library_folder_lens: [LIBRARY_FOLDERS_MAX]int,        // 0: a free place
}

LIBRARY_FOLDERS_MAX :: 4
CORE_FOLDERS_MAX :: 16

// One "game_folder_CODE=path" line; no code is a free place.
Core_Folder :: struct {
	code: [16]u8,
	code_len: int,
	path: [PATH_CAP]u8,
	path_len: int,
}
CORE_FOLDER_KEY :: "game_folder_"

// How the file names them; the numbers are the program's own (trace.Quality, Render_Size).
RENDER_QUALITY_KEYS := [3]string{"draft", "normal", "fine"}
RENDER_SIZE_KEYS := [6]string{"view", "2x", "4x", "720p", "1080p", "4k"}

// Every key the program reads. A line with another one, or a comment, is kept as it is by a save:
// a newer odinray may have written it.
SETTINGS_KEYS := [?]string{"enabled", "sounds", "palette", "game_folder", "engine", "pictures_folder", "odinray_folder",
	"library_folder", "show_speed", "autosave_minutes", "drawer_folded", "tray_folded", "shelf_folded", "things_tree", "render_quality", "render_size"}

AUTOSAVE_MINUTES :: [4]int{5, 10, 0, 1}   // in the order the Settings button goes through them

// Where exports go: the Pictures folder (rendered pictures) and the odinray folder (everything
// else, laid out inside it). Unset means beside the scene file.
EXPORT_FOLDER_KEYS :: [2]string{"pictures_folder", "odinray_folder"}

settings_export_folder :: proc(s: ^Settings, kind: int) -> string {
	return string(s.export_folders[kind][:s.export_folder_lens[kind]])
}

set_settings_export_folder :: proc(s: ^Settings, kind: int, path: string) {
	s.export_folder_lens[kind] = min(len(path), PATH_CAP)
	copy(s.export_folders[kind][:], path[:s.export_folder_lens[kind]])
}

settings_game_folder :: proc(s: ^Settings) -> string { return string(s.game_folder[:s.game_folder_len]) }
settings_engine :: proc(s: ^Settings) -> string { return string(s.engine[:s.engine_len]) }

set_settings_game_folder :: proc(s: ^Settings, path: string) {
	s.game_folder_len = min(len(path), len(s.game_folder))
	copy(s.game_folder[:], path[:s.game_folder_len])
}

// The folder of the game with this code; "" when it has none of its own.
settings_core_folder :: proc(s: ^Settings, code: string) -> string {
	for &f in s.core_folders do if f.code_len > 0 && string(f.code[:f.code_len]) == code do return string(f.path[:f.path_len])
	return ""
}

// "" takes the folder out again. False when the code or path is too long, or there is no place left.
set_settings_core_folder :: proc(s: ^Settings, code, path: string) -> bool {
	if code == "" || len(code) > len(s.core_folders[0].code) || len(path) > PATH_CAP do return false
	free: ^Core_Folder
	for &f in s.core_folders {
		if string(f.code[:f.code_len]) == code {
			free = &f
			break
		}
		if f.code_len == 0 && free == nil do free = &f
	}
	if free == nil do return false
	free^ = {}
	if path == "" do return true
	free.code_len, free.path_len = copy(free.code[:], code), copy(free.path[:], path)
	return true
}

set_settings_engine :: proc(s: ^Settings, path: string) {
	s.engine_len = min(len(path), len(s.engine))
	copy(s.engine[:], path[:s.engine_len])
}

settings_palette :: proc(s: ^Settings) -> string {
	return string(s.palette[:s.palette_len])
}

set_settings_palette :: proc(s: ^Settings, name: string) {
	s.palette_len = min(len(name), len(s.palette))
	copy(s.palette[:], name[:s.palette_len])
}

default_settings :: proc() -> Settings {
	return Settings{enabled = true, autosave_minutes = 5, render_quality = 1}
}

@(private = "file")
parse_bool :: proc(text: string) -> (value: bool, ok: bool) {
	switch {
	case strings.equal_fold(text, "true"), strings.equal_fold(text, "on"),
	     strings.equal_fold(text, "1"), strings.equal_fold(text, "yes"):
		return true, true
	case strings.equal_fold(text, "false"), strings.equal_fold(text, "off"),
	     strings.equal_fold(text, "0"), strings.equal_fold(text, "no"):
		return false, true
	}
	return false, false
}

// Read `path` as whitespace-tolerant key=value text with # or ; comments. A missing, unreadable,
// garbled or invalid file silently yields the defaults instead of failing.
load_settings :: proc(path: string) -> Settings {
	settings, _ := read_settings(path)
	return settings
}

// The same, and whether the file could be read: false when it exists but can't be (locked, say),
// so a save must not write the defaults over it. A missing file reads fine as the defaults.
read_settings :: proc(path: string) -> (settings: Settings, ok: bool) {
	settings = default_settings()
	if path == "" || !os.exists(path) do return settings, true

	data, read_err := os.read_entire_file(path, context.allocator)
	if read_err != nil do return settings, false
	defer delete(data)

	text := string(data)
	for raw_line in strings.split_lines_iterator(&text) {
		line := strings.trim_space(raw_line)
		if len(line) == 0 do continue
		if line[0] == '#' || line[0] == ';' do continue

		eq := strings.index_byte(line, '=')
		if eq <= 0 do continue
		key := strings.trim_space(line[:eq])
		value := line[eq + 1:]
		// A path may hold # or ;, so the folder and engine lines have no end-of-line comments.
		keys := EXPORT_FOLDER_KEYS
		for k, i in keys do if strings.equal_fold(key, k) {
			set_settings_export_folder(&settings, i, strings.trim_space(value))
			key = ""
		}
		if strings.equal_fold(key, "library_folder") {   // one line for each
			value = strings.trim_space(value)
			for &n, i in settings.library_folder_lens do if n == 0 && value != "" {
				n = copy(settings.library_folders[i][:], value)
				break
			}
			continue
		}
		if key == "" do continue
		if len(key) > len(CORE_FOLDER_KEY) && strings.equal_fold(key[:len(CORE_FOLDER_KEY)], CORE_FOLDER_KEY) {
			set_settings_core_folder(&settings, strings.to_lower(key[len(CORE_FOLDER_KEY):], context.temp_allocator), strings.trim_space(value))
			continue
		}
		if strings.equal_fold(key, "game_folder") || strings.equal_fold(key, "engine") {
			value = strings.trim_space(value)
			if strings.equal_fold(key, "engine") do set_settings_engine(&settings, value)
			else do set_settings_game_folder(&settings, value)
			continue
		}
		for i in 0 ..< len(value) {
			if value[i] == '#' || value[i] == ';' {
				value = value[:i]
				break
			}
		}
		value = strings.trim_space(value)
		if len(key) == 0 || len(value) == 0 do continue

		if strings.equal_fold(key, "palette") {
			set_settings_palette(&settings, value)
		} else if strings.equal_fold(key, "enabled") || strings.equal_fold(key, "sounds") {
			if parsed, ok := parse_bool(value); ok {
				settings.enabled = parsed
			}
		} else if strings.equal_fold(key, "show_speed") {
			if v, ok := parse_bool(value); ok do settings.show_speed = v
		} else if strings.equal_fold(key, "autosave_minutes") {
			for m in AUTOSAVE_MINUTES do if n, ok := strconv.parse_int(value, 10); ok && n == m do settings.autosave_minutes = m
		} else if strings.equal_fold(key, "render_quality") {
			for k, i in RENDER_QUALITY_KEYS do if strings.equal_fold(value, k) do settings.render_quality = i
		} else if strings.equal_fold(key, "render_size") {
			for k, i in RENDER_SIZE_KEYS do if strings.equal_fold(value, k) do settings.render_size = i
		} else if strings.equal_fold(key, "drawer_folded") {
			if parsed, ok := parse_bool(value); ok do settings.drawer_folded = parsed
		} else if strings.equal_fold(key, "tray_folded") {
			if parsed, ok := parse_bool(value); ok do settings.tray_folded = parsed
		} else if strings.equal_fold(key, "shelf_folded") {
			if parsed, ok := parse_bool(value); ok do settings.shelf_folded = parsed
		} else if strings.equal_fold(key, "things_tree") {
			if parsed, ok := parse_bool(value); ok do settings.things_tree = parsed
		}
	}
	return settings, true
}

// Copy the lines of the file as it is now that this program does not know. False when it can't be read.
@(private = "file")
write_unknown_lines :: proc(b: ^strings.Builder, path: string) -> bool {
	if !os.exists(path) do return true
	data, err := os.read_entire_file(path, context.temp_allocator)
	if err != nil do return false
	text := string(data)
	next: for raw_line in strings.split_lines_iterator(&text) {
		line := strings.trim_space(raw_line)
		if line == "" do continue
		if line[0] != '#' && line[0] != ';' {
			eq := strings.index_byte(line, '=')
			if eq <= 0 do continue
			key := strings.trim_space(line[:eq])
			for known in SETTINGS_KEYS do if strings.equal_fold(key, known) do continue next
			if strings.has_prefix(strings.to_lower(key, context.temp_allocator), CORE_FOLDER_KEY) do continue   // these are written above
		}
		strings.write_string(b, line)
		strings.write_byte(b, '\n')
	}
	return true
}

// Write the settings as plain text key=value lines, creating the parent directory if needed.
save_settings :: proc(path: string, settings: Settings) -> bool {
	if path == "" do return false
	dir := filepath.dir(path)
	if dir != "" && dir != "." {
		if err := os.make_directory_all(dir); err != nil && !os.is_dir(dir) do return false
	}
	settings := settings
	b := strings.builder_make(context.temp_allocator)
	strings.write_string(&b, "enabled=true\n" if settings.enabled else "enabled=false\n")
	if p := settings_palette(&settings); p != "" {
		strings.write_string(&b, "palette=")
		strings.write_string(&b, p)
		strings.write_byte(&b, '\n')
	}
	if p := settings_game_folder(&settings); p != "" {
		strings.write_string(&b, "game_folder=")
		strings.write_string(&b, p)
		strings.write_byte(&b, '\n')
	}
	for &f in settings.core_folders do if f.code_len > 0 {
		strings.write_string(&b, CORE_FOLDER_KEY)
		strings.write_string(&b, string(f.code[:f.code_len]))
		strings.write_byte(&b, '=')
		strings.write_string(&b, string(f.path[:f.path_len]))
		strings.write_byte(&b, '\n')
	}
	if p := settings_engine(&settings); p != "" {
		strings.write_string(&b, "engine=")
		strings.write_string(&b, p)
		strings.write_byte(&b, '\n')
	}
	for k, i in EXPORT_FOLDER_KEYS do if p := settings_export_folder(&settings, i); p != "" {
		strings.write_string(&b, k)
		strings.write_byte(&b, '=')
		strings.write_string(&b, p)
		strings.write_byte(&b, '\n')
	}
	if settings.show_speed do strings.write_string(&b, "show_speed=true\n")
	for n, i in settings.library_folder_lens do if n > 0 {
		strings.write_string(&b, "library_folder=")
		strings.write_string(&b, string(settings.library_folders[i][:n]))
		strings.write_byte(&b, '\n')
	}
	if settings.autosave_minutes != default_settings().autosave_minutes {
		strings.write_string(&b, "autosave_minutes=")
		strings.write_int(&b, settings.autosave_minutes)
		strings.write_byte(&b, '\n')
	}
	if settings.drawer_folded do strings.write_string(&b, "drawer_folded=true\n")
	if settings.tray_folded do strings.write_string(&b, "tray_folded=true\n")
	if settings.shelf_folded do strings.write_string(&b, "shelf_folded=true\n")
	if settings.things_tree do strings.write_string(&b, "things_tree=true\n")
	if settings.render_quality != default_settings().render_quality {
		strings.write_string(&b, "render_quality=")
		strings.write_string(&b, RENDER_QUALITY_KEYS[settings.render_quality])
		strings.write_byte(&b, '\n')
	}
	if settings.render_size != default_settings().render_size {
		strings.write_string(&b, "render_size=")
		strings.write_string(&b, RENDER_SIZE_KEYS[settings.render_size])
		strings.write_byte(&b, '\n')
	}
	if !write_unknown_lines(&b, path) do return false
	return savefile.write(path, b.buf[:]) == nil
}

// Full path of odinray's settings file under SDL's preference directory. Returns a string
// allocated with context.allocator; the caller deletes it. An empty result means SDL could
// not provide a preference directory, so the caller should skip loading/saving.
settings_path :: proc() -> string {
	pref := sdl.GetPrefPath("odinray", "odinray")
	if pref == nil do return ""
	base := string(cstring(pref))
	if len(base) == 0 {
		sdl.free(cast(rawptr)pref)
		return ""
	}
	sep := ""
	if base[len(base) - 1] != '/' && base[len(base) - 1] != '\\' do sep = "/"
	out := strings.concatenate({base, sep, SETTINGS_FILE_NAME}, context.allocator)
	sdl.free(cast(rawptr)pref)
	return out
}
