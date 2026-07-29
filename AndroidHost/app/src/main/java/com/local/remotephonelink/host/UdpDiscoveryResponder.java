package com.local.remotephonelink.host;

import java.io.Closeable;
import java.io.IOException;
import java.net.DatagramPacket;
import java.net.DatagramSocket;
import java.net.InetSocketAddress;
import java.nio.charset.StandardCharsets;

/**
 * UDP subnet-probe fallback for LAN discovery.
 *
 * NsdManager is unreliable on a number of Android builds (silent discovery
 * failures on Android 9, listener state-machine bugs) and many routers
 * filter multicast entirely. When the Mac's mDNS browse returns nothing, it
 * broadcasts a small probe; this responder answers with exactly the same
 * non-sensitive fields that the NSD TXT record already advertises. No
 * pairing material is ever included, and only the exact probe payload is
 * answered.
 */
final class UdpDiscoveryResponder implements Closeable {
    static final int PORT = 38_474;
    static final byte[] PROBE = "RPLDISC1".getBytes(StandardCharsets.UTF_8);

    private final String publicId;
    private final String serviceName;
    private DatagramSocket socket;

    UdpDiscoveryResponder(String publicId, String serviceName) {
        this.publicId = publicId;
        this.serviceName = serviceName;
    }

    synchronized boolean start(int tcpPort, boolean paired) {
        return start(tcpPort, paired, PORT);
    }

    synchronized boolean start(int tcpPort, boolean paired, int listenPort) {
        closeSocket();
        DatagramSocket bound;
        try {
            bound = new DatagramSocket(null);
            bound.setReuseAddress(true);
            bound.bind(new InetSocketAddress(listenPort));
        } catch (IOException | SecurityException error) {
            // The fallback is best-effort; mDNS remains the primary path.
            return false;
        }
        socket = bound;
        byte[] response = buildResponse(publicId, serviceName, tcpPort, paired);
        Thread listener = new Thread(
                () -> listenLoop(bound, response),
                "rpl-udp-discovery"
        );
        listener.setDaemon(true);
        listener.start();
        return true;
    }

    synchronized int localPort() {
        DatagramSocket active = socket;
        return active == null ? -1 : active.getLocalPort();
    }

    private static void listenLoop(DatagramSocket socket, byte[] response) {
        byte[] buffer = new byte[64];
        while (!socket.isClosed()) {
            try {
                DatagramPacket packet = new DatagramPacket(buffer, buffer.length);
                socket.receive(packet);
                if (!isProbe(packet.getData(), packet.getOffset(), packet.getLength())) {
                    continue;
                }
                socket.send(new DatagramPacket(
                        response,
                        response.length,
                        packet.getAddress(),
                        packet.getPort()
                ));
            } catch (IOException error) {
                if (socket.isClosed()) {
                    return;
                }
            } catch (RuntimeException error) {
                // A malformed datagram must never escape the daemon thread.
                if (socket.isClosed()) {
                    return;
                }
            }
        }
    }

    static boolean isProbe(byte[] data, int offset, int length) {
        int effective = length;
        if (effective == PROBE.length + 1 && data[offset + PROBE.length] == '\n') {
            effective = PROBE.length;
        }
        if (effective != PROBE.length) {
            return false;
        }
        for (int index = 0; index < PROBE.length; index++) {
            if (data[offset + index] != PROBE[index]) {
                return false;
            }
        }
        return true;
    }

    /**
     * Builds the reply by hand instead of org.json so this class stays
     * usable in the JVM protocol self test. Every interpolated value is
     * already constrained: the public id is lowercase hex and the service
     * name has been sanitised to letters, digits, '_' and '-'.
     */
    static byte[] buildResponse(
            String publicId,
            String serviceName,
            int tcpPort,
            boolean paired
    ) {
        String response = "{\"proto\":1,\"id\":\"" + publicId
                + "\",\"name\":\"" + serviceName
                + "\",\"port\":" + tcpPort
                + ",\"state\":\"" + (paired ? "paired-ready" : "pairing-required")
                + "\"}\n";
        return response.getBytes(StandardCharsets.UTF_8);
    }

    @Override
    public synchronized void close() {
        closeSocket();
    }

    private void closeSocket() {
        if (socket != null) {
            socket.close();
            socket = null;
        }
    }
}
