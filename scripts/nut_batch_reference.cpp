/* Original read-only adapter: call the separately built fixed libnutclient.
 * No upstream implementation is embedded. Single- and multi-device public APIs. */
#include <nutclient.h>
#include <cstdlib>
#include <iostream>
#include <string>
#include <set>

static void print_string(const std::string& value)
{
    std::cout << '"';
    for (unsigned char ch : value) {
        if (ch == '"' || ch == '\\') std::cout << '\\' << ch;
        else if (ch < 32) {
            const char *hex = "0123456789abcdef";
            std::cout << "\\u00" << hex[ch >> 4] << hex[ch & 15];
        } else std::cout << ch;
    }
    std::cout << '"';
}

static void print_vector(const std::vector<std::string>& values)
{
    std::cout << '[';
    bool first = true;
    for (const auto& value : values) {
        if (!first) std::cout << ',';
        first = false;
        print_string(value);
    }
    std::cout << ']';
}

static void print_values(const std::map<std::string, std::vector<std::string>>& values)
{
    std::cout << '{';
    bool first = true;
    for (const auto& variable : values) {
        if (!first) std::cout << ',';
        first = false;
        print_string(variable.first);
        std::cout << ':';
        print_vector(variable.second);
    }
    std::cout << '}';
}

// Original observation code only; all object operations call the public library.
static void print_device(const nut::Device& device)
{
    std::cout << "{\"name\":";
    print_string(device.getName());
    std::cout << ",\"valid\":" << (device.isOk() ? "true" : "false")
              << ",\"bound\":" << (device.getClient() ? "true" : "false") << '}';
}

template<class Member> static void print_member(const Member& member)
{
    std::cout << "{\"name\":";
    print_string(member.getName());
    std::cout << ",\"valid\":" << (member.isOk() ? "true" : "false")
              << ",\"bound\":" << (member.getDevice() ? "true" : "false") << '}';
}

template<class Member> static void print_members(const std::set<Member>& members)
{
    std::cout << '[';
    bool first = true;
    for (const auto& member : members) {
        if (!first) std::cout << ',';
        first = false;
        print_member(member);
    }
    std::cout << ']';
}

static void member_observation(nut::TcpClient& client, const std::string& mode,
                               const std::string& key)
{
    if (mode == "has-members") {
        const bool variable = client.hasDeviceVariable("demo", key);
        const bool command = client.hasDeviceCommand("demo", key);
        std::cout << "{\"variable\":" << (variable ? "true" : "false")
                  << ",\"command\":" << (command ? "true" : "false") << "}\n";
        return;
    }
    // Keep Device objects alive at stable addresses throughout all child reads.
    auto device = client.getDevice("demo");
    if (mode == "members-var") { print_members(device.getVariables()); }
    else if (mode == "members-rw") { print_members(device.getRWVariables()); }
    else if (mode == "members-cmd") { print_members(device.getCommands()); }
    else if (mode == "members-empty") {
        const auto variables = device.getVariables();
        const auto writable = device.getRWVariables();
        const auto commands = device.getCommands();
        std::cout << "{\"variables\":"; print_members(variables);
        std::cout << ",\"writable\":"; print_members(writable);
        std::cout << ",\"commands\":"; print_members(commands); std::cout << '}';
    } else if (mode == "members-missing") {
        const auto variable = device.getVariable("missing");
        const auto other_var = device.getVariable("other");
        const auto command = device.getCommand("missing");
        const auto other_cmd = device.getCommand("other");
        // Null-parent members are inspected only; do not call unchecked getters.
        std::cout << "{\"variable\":"; print_member(variable);
        std::cout << ",\"command\":"; print_member(command);
        std::cout << ",\"missing_vars_equal\":" << (variable == other_var ? "true" : "false")
                  << ",\"missing_cmds_equal\":" << (command == other_cmd ? "true" : "false") << '}';
    } else if (mode == "members-identity") {
        auto other = client.getDevice("demo");
        auto& alias = device;
        const auto variable = device.getVariable("x");
        const auto same_var = alias.getVariable("x");
        const auto other_var = other.getVariable("x");
        const auto command = device.getCommand("x");
        const auto same_cmd = alias.getCommand("x");
        const auto other_cmd = other.getCommand("x");
        std::cout << "{\"devices_equal\":" << (device == other ? "true" : "false")
                  << ",\"same_var\":" << (variable == same_var ? "true" : "false")
                  << ",\"different_var\":" << (variable == other_var ? "true" : "false")
                  << ",\"same_cmd\":" << (command == same_cmd ? "true" : "false")
                  << ",\"different_cmd\":" << (command == other_cmd ? "true" : "false")
                  << ",\"parent_equal\":" << (*variable.getDevice() == device ? "true" : "false") << '}';
    } else if (mode == "members-error") {
        std::string var_error, cmd_error;
        try { device.getVariable("x"); } catch (const nut::NutException& e) { var_error = e.what(); }
        const bool var_connected = client.isConnected();
        auto variable = device.getVariable("x");
        const auto value = variable.getValue();
        try { device.getCommand("x"); } catch (const nut::NutException& e) { cmd_error = e.what(); }
        const bool cmd_connected = client.isConnected();
        auto command = device.getCommand("x");
        const auto description = command.getDescription();
        std::cout << "{\"variable_error\":"; print_string(var_error);
        std::cout << ",\"connected_after_var_error\":" << (var_connected ? "true" : "false");
        std::cout << ",\"value\":"; print_vector(value);
        std::cout << ",\"command_error\":"; print_string(cmd_error);
        std::cout << ",\"connected_after_cmd_error\":" << (cmd_connected ? "true" : "false");
        std::cout << ",\"description\":"; print_string(description); std::cout << '}';
    } else {
        const bool empty = mode == "members-bound-empty";
        auto variable = device.getVariable(empty ? "" : "ups.标签");
        auto command = device.getCommand(empty ? "" : "test.标签");
        const auto value = variable.getValue();
        const auto var_desc = variable.getDescription();
        const auto cmd_desc = command.getDescription();
        std::cout << "{\"variable\":"; print_member(variable);
        std::cout << ",\"command\":"; print_member(command);
        std::cout << ",\"value\":"; print_vector(value);
        std::cout << ",\"variable_description\":"; print_string(var_desc);
        std::cout << ",\"command_description\":"; print_string(cmd_desc);
        client.disconnect();
        std::cout << ",\"var_valid_after_close\":" << (variable.isOk() ? "true" : "false")
                  << ",\"cmd_valid_after_close\":" << (command.isOk() ? "true" : "false")
                  << ",\"parent_closed\":" << (!client.isConnected() ? "true" : "false") << '}';
    }
    std::cout << '\n';
}

static void device_observation(nut::TcpClient& client, const std::string& mode,
                               const std::string& name)
{
    if (mode == "devices") {
        const auto devices = client.getDevices();
        std::cout << '[';
        bool first = true;
        for (const auto& device : devices) {
            if (!first) std::cout << ',';
            first = false;
            print_device(device);
        }
        std::cout << "]\n";
        return;
    }
    if (mode == "has") {
        const bool found = client.hasDevice(name);
        std::cout << (found ? "true\n" : "false\n");
        return;
    }
    auto device = client.getDevice(name);
    const auto copy = device;
    std::cout << "{\"device\":";
    print_device(device);
    std::cout << ",\"copy_equal\":" << (copy == device ? "true" : "false")
              << ",\"same_parent\":" << (device.getClient() == &client ? "true" : "false");
    if (mode == "read") {
        const auto description = device.getDescription();
        const auto values = device.getVariableValue("ups.status");
        const auto all = device.getVariableValues();
        const auto variables = device.getVariableNames();
        const auto writable = device.getRWVariableNames();
        const auto commands = device.getCommandNames();
        std::cout << ",\"description\":"; print_string(description);
        std::cout << ",\"values\":"; print_vector(values);
        std::cout << ",\"all\":"; print_values(all);
        std::cout << ",\"variables\":"; print_vector({variables.begin(), variables.end()});
        std::cout << ",\"writable\":"; print_vector({writable.begin(), writable.end()});
        std::cout << ",\"commands\":"; print_vector({commands.begin(), commands.end()});
    } else if (mode == "error") {
        try {
            const auto names = device.getCommandNames();
            std::cout << ",\"unexpected_names\":";
            print_vector({names.begin(), names.end()});
        } catch (const nut::NutException& error) {
            std::cout << ",\"error\":"; print_string(error.what());
        }
        std::cout << ",\"connected_after_error\":" << (client.isConnected() ? "true" : "false");
        const auto follow = device.getVariableValue("ups.status");
        std::cout << ",\"follow\":"; print_vector(follow);
    } else if (!device.isOk()) {
        std::cout << ",\"invalid_reads\":[";
        for (int i = 0; i < 6; ++i) {
            if (i) std::cout << ',';
            try {
                switch (i) {
                case 0: device.getDescription(); break;
                case 1: device.getVariableValue("ups.status"); break;
                case 2: device.getVariableValues(); break;
                case 3: device.getVariableNames(); break;
                case 4: device.getRWVariableNames(); break;
                case 5: device.getCommandNames(); break;
                }
                print_string("unexpected success");
            } catch (const nut::NutException& error) { print_string(error.what()); }
        }
        std::cout << ']';
    }
    client.disconnect();
    std::cout << ",\"valid_after_close\":" << (device.isOk() ? "true" : "false")
              << ",\"connected_after_close\":" << (client.isConnected() ? "true" : "false") << "}\n";
}

// Only public lifecycle/read calls. No credentials are read from the environment.
static void reconnect_observation(nut::TcpClient& client, const std::string& mode)
{
    if (mode == "objects") {
        auto device = client.getDevice("demo");
        auto variable = device.getVariable("x");
        auto command = device.getCommand("x");
        const auto before = variable.getValue();
        client.disconnect();
        const bool device_valid = device.isOk(), var_valid = variable.isOk(), cmd_valid = command.isOk();
        const bool closed = !client.isConnected();
        client.connect();
        const bool connected = client.isConnected();
        const auto after = variable.getValue();
        const auto var_desc = variable.getDescription();
        const auto cmd_desc = command.getDescription();
        const bool member_equal = variable == device.getVariable("x");
        const bool device_equal = device == client.getDevice("demo");
        std::cout << "{\"before\":"; print_vector(before);
        std::cout << ",\"valid_closed\":[" << (device_valid ? "true" : "false") << ','
                  << (var_valid ? "true" : "false") << ',' << (cmd_valid ? "true" : "false") << ']'
                  << ",\"closed_before\":" << (closed ? "true" : "false")
                  << ",\"connected_after\":" << (connected ? "true" : "false") << ",\"after\":";
        print_vector(after);
        std::cout << ",\"var_desc\":"; print_string(var_desc);
        std::cout << ",\"cmd_desc\":"; print_string(cmd_desc);
        std::cout << ",\"member_equal\":" << (member_equal ? "true" : "false")
                  << ",\"device_equal\":" << (device_equal ? "true" : "false") << "}\n";
    } else if (mode == "repeat") {
        std::cout << "{\"values\":[";
        print_vector(client.getDeviceVariableValue("demo", "x"));
        bool closed[2], connected[2];
        for (int i=0; i<2; ++i) {
            client.disconnect();
            closed[i] = !client.isConnected();
            client.connect();
            connected[i] = client.isConnected();
            std::cout << ','; print_vector(client.getDeviceVariableValue("demo", "x"));
        }
        std::cout << "],\"connected\":[true," << (!closed[0] ? "true" : "false") << ','
                  << (connected[0] ? "true" : "false") << ',' << (!closed[1] ? "true" : "false") << ','
                  << (connected[1] ? "true" : "false") << "]}\n";
    } else {
        std::cout << '{';
        if (mode == "eof") {
            bool failed = false;
            try { client.getDeviceVariableValue("demo", "x"); }
            catch (const nut::IOException&) { failed = true; }
            std::cout << "\"read_failed\":" << (failed ? "true" : "false");
        } else {
            const auto before = client.getDeviceVariableValue("demo", "x");
            std::cout << "\"before\":"; print_vector(before);
            client.disconnect();
        }
        std::cout << ",\"closed_before\":" << (!client.isConnected() ? "true" : "false");
        if (mode == "refused") {
            bool failed = false;
            try { client.connect(); } catch (const nut::IOException&) { failed = true; }
            std::cout << ",\"reconnect_failed\":" << (failed ? "true" : "false")
                      << ",\"connected_after\":" << (client.isConnected() ? "true" : "false");
        } else {
            client.connect();
            std::cout << ",\"connected_after\":" << (client.isConnected() ? "true" : "false") << ",\"after\":";
            print_vector(client.getDeviceVariableValue("demo", "x"));
        }
        std::cout << "}\n";
    }
}

static const char* tracking_status_name(nut::TrackingResult result)
{
    switch (result) {
    case nut::TrackingResult::PENDING: return "PENDING";
    case nut::TrackingResult::SUCCESS: return "SUCCESS";
    case nut::TrackingResult::UNKNOWN: return "UNKNOWN";
    case nut::TrackingResult::INVALID_ARGUMENT: return "INVALID_ARGUMENT";
    case nut::TrackingResult::FAILURE: return "FAILURE";
    }
    return "UNEXPECTED";
}

// GET-only public feature/tracking observations. No feature setter or task.
static void feature_observation(nut::TcpClient& client, const std::string& mode,
                                const std::string& key)
{
    if (mode == "features") {
        const bool disabled_supported = client.hasFeature(nut::Client::TRACKING);
        const bool enabled_supported = client.hasFeature(nut::Client::TRACKING);
        const bool enabled = client.isFeatureEnabled(nut::Client::TRACKING);
        const bool disabled = client.isFeatureEnabled(nut::Client::TRACKING);
        std::cout << "{\"disabled_supported\":" << (disabled_supported ? "true" : "false")
                  << ",\"enabled_supported\":" << (enabled_supported ? "true" : "false")
                  << ",\"enabled\":" << (enabled ? "true" : "false")
                  << ",\"disabled\":" << (disabled ? "true" : "false") << "}\n";
    } else if (mode == "closed") {
        client.disconnect();
        const bool supported = client.hasFeature(nut::Client::TRACKING);
        const auto empty = client.getTrackingResult("");
        bool state_failed = false, nonempty_failed = false;
        try { client.isFeatureEnabled(nut::Client::TRACKING); }
        catch (const nut::NotConnectedException&) { state_failed = true; }
        try { client.getTrackingResult("fixture-id"); }
        catch (const nut::NotConnectedException&) { nonempty_failed = true; }
        std::cout << "{\"supported\":" << (supported ? "true" : "false") << ",\"empty\":";
        print_string(tracking_status_name(empty));
        std::cout << ",\"state_failed\":" << (state_failed ? "true" : "false")
                  << ",\"nonempty_failed\":" << (nonempty_failed ? "true" : "false") << "}\n";
    } else if (mode == "tracking-sequence") {
        std::cout << '['; print_string(tracking_status_name(client.getTrackingResult("")));
        for (int i=0; i<9; ++i) {
            std::cout << ','; print_string(tracking_status_name(client.getTrackingResult("fixture-id")));
        }
        std::cout << ','; print_string(tracking_status_name(client.getTrackingResult(""))); std::cout << "]\n";
    } else if (mode == "tracking") {
        const auto result = client.getTrackingResult(key);
        std::cout << "{\"status\":"; print_string(tracking_status_name(result)); std::cout << "}\n";
    } else if (mode == "has") {
        const bool supported = client.hasFeature(key);
        std::cout << "{\"supported\":" << (supported ? "true" : "false") << "}\n";
    } else {
        try {
            const bool enabled = client.isFeatureEnabled(key);
            std::cout << "{\"enabled\":" << (enabled ? "true" : "false") << "}\n";
        } catch (const nut::NutException& error) {
            std::cout << "{\"error\":"; print_string(error.what()); std::cout << "}\n";
        }
    }
}

int main(int argc, char **argv)
{
    if (argc < 4) return 2;
    const std::string mode = argv[3];
    const bool multi = mode == "--multi";
    const bool follow = mode == "--multi-follow";
    const bool list_follow = mode == "--list-follow";
    const bool device_mode = mode == "--device";
    const bool reconnect_mode = mode == "--reconnect";
    const bool feature_mode = mode == "--feature";
    const bool single_value = mode == "--values";
    const bool description = mode == "--ups-desc" || mode == "--var-desc" || mode == "--cmd-desc";
    const bool names = mode == "--ups-names" || mode == "--var-names" || mode == "--rw-names" || mode == "--cmd-names";
    if (feature_mode) {
        if (argc != 6) return 2;
    } else if (reconnect_mode) {
        if (argc != 5) return 2;
    } else if (device_mode) {
        if (argc != 6) return 2;
    } else if (names) {
        if (argc != (mode == "--ups-names" ? 4 : 5)) return 2;
    } else if (single_value || description) {
        if (argc != (mode == "--ups-desc" ? 5 : 6)) return 2;
    } else if (follow) {
        if (argc < 7) return 2;
    } else if (list_follow) {
        if (argc != 6) return 2;
    } else if (!multi && argc != 4) return 2;
    try {
        nut::TcpClient client;
        // The public empty-set operation needs no connection at all.
        if (!multi || argc > 4)
            client.connect(argv[1], static_cast<uint16_t>(std::atoi(argv[2])));
        if (feature_mode) {
            feature_observation(client, argv[4], argv[5]);
            return 0;
        }
        if (reconnect_mode) {
            reconnect_observation(client, argv[4]);
            return 0;
        }
        if (device_mode) {
            try {
                const std::string object_mode = argv[4];
                if (object_mode == "has-members" || object_mode.find("members-") == 0)
                    member_observation(client, object_mode, argv[5]);
                else
                    device_observation(client, object_mode, argv[5]);
            } catch (const nut::NutException& error) {
                std::cout << "{\"error\":";
                print_string(error.what());
                std::cout << "}\n";
            }
            return 0;
        }
        if (follow || list_follow) {
            std::cout << (list_follow ? "{\"list\":" : "{\"aggregate\":");
            try {
                if (list_follow) {
                    const std::string kind = argv[4];
                    if (kind == "MAP") {
                        const auto values = client.getDeviceVariableValues(argv[5]);
                        std::cout << "{\"values\":";
                        print_values(values);
                    } else {
                        const auto result = kind == "UPS" ? client.getDeviceNames() :
                            kind == "VAR" ? client.getDeviceVariableNames(argv[5]) :
                            kind == "RW" ? client.getDeviceRWVariableNames(argv[5]) :
                            client.getDeviceCommandNames(argv[5]);
                        std::cout << "{\"values\":";
                        print_vector(std::vector<std::string>(result.begin(), result.end()));
                    }
                } else {
                    const std::set<std::string> devices(argv + 6, argv + argc);
                    const auto values = client.getDevicesVariableValues(devices);
                    std::cout << "{\"values\":{";
                    bool first = true;
                    for (const auto& device : values) {
                        if (!first) std::cout << ',';
                        first = false;
                        print_string(device.first);
                        std::cout << ':';
                        print_values(device.second);
                    }
                    std::cout << '}';
                }
                std::cout << '}';
            } catch (const nut::NutException& error) {
                std::cout << "{\"error\":";
                print_string(error.what());
                std::cout << '}';
            }
            std::cout << (list_follow ? ",\"connected_after_list\":" : ",\"connected_after_aggregate\":")
                      << (client.isConnected() ? "true" : "false")
                      << ",\"follow\":[";
            for (int i = 0; i < 2; ++i) {
                if (i) std::cout << ',';
                try {
                    const auto values = client.getDeviceVariableValue(
                        list_follow ? "demo" : argv[4], list_follow ? "ups.status" : argv[5]);
                    std::cout << "{\"values\":";
                    print_vector(values);
                    std::cout << '}';
                } catch (const nut::NutException& error) {
                    std::cout << "{\"error\":";
                    print_string(error.what());
                    std::cout << '}';
                }
            }
            std::cout << "],\"connected_after_follow\":"
                      << (client.isConnected() ? "true" : "false") << "}\n";
            return 0;
        }
        if (names) {
            const auto result = mode == "--ups-names" ? client.getDeviceNames() :
                mode == "--var-names" ? client.getDeviceVariableNames(argv[4]) :
                mode == "--rw-names" ? client.getDeviceRWVariableNames(argv[4]) :
                client.getDeviceCommandNames(argv[4]);
            print_vector(std::vector<std::string>(result.begin(), result.end()));
            std::cout << '\n';
            return 0;
        }
        if (description) {
            print_string(mode == "--ups-desc" ? client.getDeviceDescription(argv[4]) :
                mode == "--var-desc" ? client.getDeviceVariableDescription(argv[4], argv[5]) :
                client.getDeviceCommandDescription(argv[4], argv[5]));
            std::cout << '\n';
            return 0;
        }
        if (single_value) {
            print_vector(client.getDeviceVariableValue(argv[4], argv[5]));
            std::cout << '\n';
            return 0;
        }
        if (!multi) {
            print_values(client.getDeviceVariableValues(argv[3]));
            std::cout << '\n';
            return 0;
        }
        const std::set<std::string> devices(argv + 4, argv + argc);
        const auto values = client.getDevicesVariableValues(devices);
        std::cout << '{';
        bool first = true;
        for (const auto& device : values) {
            if (!first) std::cout << ',';
            first = false;
            print_string(device.first);
            std::cout << ':';
            print_values(device.second);
        }
        std::cout << "}\n";
        return 0;
    } catch (const std::exception& error) {
        std::cerr << "Error: " << error.what() << '\n';
        return 1;
    }
}
