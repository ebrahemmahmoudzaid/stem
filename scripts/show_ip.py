"""Print this computer's LAN IP address(es) to enter in the SmartGrade app."""
import socket


def lan_ips():
    ips = set()
    try:  # the interface used for the default route (no packets are sent)
        s = socket.socket(socket.AF_INET, socket.SOCK_DGRAM)
        s.connect(("8.8.8.8", 80))
        ips.add(s.getsockname()[0])
        s.close()
    except OSError:
        pass
    try:
        for info in socket.getaddrinfo(socket.gethostname(), None, socket.AF_INET):
            ips.add(info[4][0])
    except OSError:
        pass
    return sorted(ip for ip in ips if not ip.startswith("127."))


if __name__ == "__main__":
    ips = lan_ips()
    print("=" * 60)
    if ips:
        print(" Enter this in the SmartGrade app (Settings > Server URL):")
        for ip in ips:
            print(f"     http://{ip}:8000")
    else:
        print(" Could not detect LAN IP. Run 'ipconfig' and use the IPv4 Address of your Wi-Fi adapter.")
    print(" Phone and PC must be on the same Wi-Fi network.")
    print("=" * 60)
