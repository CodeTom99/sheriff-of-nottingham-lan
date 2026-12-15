#pragma once

#include <memory>

#include <godot_cpp/classes/ref_counted.hpp>
#include <godot_cpp/variant/string.hpp>

namespace ndh {
class Engine;
}

namespace godot {

class NDHGameCore : public RefCounted {
	GDCLASS(NDHGameCore, RefCounted)

public:
	NDHGameCore();
	~NDHGameCore() override;

	String start_game(const String &config_json);
	String apply_action(int player_id, const String &action_json);
	String get_view(int viewer_id);
	String get_catalog();
	bool is_started() const;

protected:
	static void _bind_methods();

private:
	std::unique_ptr<ndh::Engine> engine_;
};

} // namespace godot
