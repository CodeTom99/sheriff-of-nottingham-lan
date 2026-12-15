# Project build options for SCons.
# The rule engine and JSON binding use C++ exceptions, so exception handling
# must stay enabled (godot-cpp disables it by default).
disable_exceptions = False
