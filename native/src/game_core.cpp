#include "game_core.h"

#include "ndh_engine.h"

#include <godot_cpp/core/class_db.hpp>

using namespace godot;

namespace {

std::string to_utf8(const String &value) {
	const CharString utf8 = value.utf8();
	return std::string(utf8.get_data(), static_cast<size_t>(utf8.length()));
}

String from_json(const nlohmann::json &value) {
	const std::string dumped = value.dump();
	return String::utf8(dumped.c_str());
}

} // namespace

NDHGameCore::NDHGameCore() :
		engine_(std::make_unique<ndh::Engine>()) {}

NDHGameCore::~NDHGameCore() = default;

String NDHGameCore::start_game(const String &config_json) {
	nlohmann::json parsed = nlohmann::json::parse(to_utf8(config_json), nullptr, false);
	if (parsed.is_discarded()) {
		return from_json(nlohmann::json{{"ok", false}, {"error", "invalid JSON"}});
	}
	return from_json(engine_->start_game(parsed));
}

String NDHGameCore::apply_action(int player_id, const String &action_json) {
	nlohmann::json parsed = nlohmann::json::parse(to_utf8(action_json), nullptr, false);
	if (parsed.is_discarded()) {
		return from_json(nlohmann::json{{"ok", false}, {"error", "invalid JSON"}});
	}
	return from_json(engine_->apply_action(player_id, parsed));
}

String NDHGameCore::get_view(int viewer_id) {
	return from_json(engine_->get_view(viewer_id));
}

String NDHGameCore::get_catalog() {
	return from_json(ndh::Engine::get_catalog());
}

bool NDHGameCore::is_started() const {
	return engine_->is_started();
}

void NDHGameCore::_bind_methods() {
	ClassDB::bind_method(D_METHOD("start_game", "config_json"), &NDHGameCore::start_game);
	ClassDB::bind_method(D_METHOD("apply_action", "player_id", "action_json"), &NDHGameCore::apply_action);
	ClassDB::bind_method(D_METHOD("get_view", "viewer_id"), &NDHGameCore::get_view);
	ClassDB::bind_method(D_METHOD("get_catalog"), &NDHGameCore::get_catalog);
	ClassDB::bind_method(D_METHOD("is_started"), &NDHGameCore::is_started);
}
