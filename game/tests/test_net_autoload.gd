extends SceneTree


func _initialize() -> void:
	call_deferred("_run")


func _run() -> void:
	await process_frame
	print("Net exists: ", root.has_node("Net"))
	if root.has_node("Net"):
		var net = root.get_node("Net")
		print("Net script: ", net.get_script().resource_path if net.get_script() else "<none>")
		print("IPs: ", net.local_ipv4_addresses())
	quit()
