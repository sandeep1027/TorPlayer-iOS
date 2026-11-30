// Shares one file from this machine, slowly, so that the streaming check has a
// download that is still arriving. Prints the magnet link and runs until killed.
#include <chrono>
#include <cstdint>
#include <fstream>
#include <iostream>
#include <iterator>
#include <string>
#include <thread>
#include <vector>

#include <libtorrent/create_torrent.hpp>
#include <libtorrent/ip_filter.hpp>
#include <libtorrent/magnet_uri.hpp>
#include <libtorrent/session.hpp>
#include <libtorrent/session_params.hpp>
#include <libtorrent/settings_pack.hpp>
#include <libtorrent/torrent_info.hpp>

int main(int argc, char *argv[]) {
    if (argc != 4) {
        std::cerr << "usage: seeder <folder> <file name> <bytes per second>\n";
        return 2;
    }
    const std::string folder = argv[1];
    lt::file_storage files;
    lt::add_files(files, folder + "/" + argv[2]);
    lt::create_torrent maker(files);
    lt::set_piece_hashes(maker, folder);
    std::vector<char> bytes;
    lt::bencode(std::back_inserter(bytes), maker.generate());

    lt::settings_pack pack;
    pack.set_str(lt::settings_pack::listen_interfaces, "127.0.0.1:6891");
    pack.set_bool(lt::settings_pack::enable_dht, false);
    pack.set_bool(lt::settings_pack::enable_lsd, false);
    pack.set_bool(lt::settings_pack::enable_upnp, false);
    pack.set_bool(lt::settings_pack::enable_natpmp, false);
    pack.set_int(lt::settings_pack::upload_rate_limit, std::stoi(argv[3]));
    lt::session session{lt::session_params(pack)};

    // Peers on this machine are exempt from rate limits unless told otherwise.
    lt::ip_filter everyone;
    everyone.add_rule(lt::make_address("0.0.0.0"), lt::make_address("255.255.255.255"),
                      1u << static_cast<std::uint32_t>(lt::session::global_peer_class_id));
    session.set_peer_class_filter(everyone);

    lt::add_torrent_params params;
    params.ti = std::make_shared<lt::torrent_info>(bytes, lt::from_span);
    params.save_path = folder;
    params.flags |= lt::torrent_flags::seed_mode;
    params.flags &= ~lt::torrent_flags::auto_managed;
    params.flags &= ~lt::torrent_flags::paused;
    session.add_torrent(params);

    std::cout << lt::make_magnet_uri(params) << "&x.pe=127.0.0.1:6891" << std::endl;
    for (;;) std::this_thread::sleep_for(std::chrono::seconds(1));
}
