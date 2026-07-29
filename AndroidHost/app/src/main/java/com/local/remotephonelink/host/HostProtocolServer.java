package com.local.remotephonelink.host;

import java.io.BufferedOutputStream;
import java.io.BufferedWriter;
import java.io.Closeable;
import java.io.IOException;
import java.io.OutputStream;
import java.io.OutputStreamWriter;
import java.io.BufferedReader;
import java.io.InputStreamReader;
import java.net.InetSocketAddress;
import java.net.InetAddress;
import java.net.BindException;
import java.net.ServerSocket;
import java.net.Socket;
import java.nio.charset.StandardCharsets;
import java.util.concurrent.ExecutorService;
import java.util.concurrent.Executors;
import java.util.concurrent.TimeUnit;
import java.util.Set;
import java.util.concurrent.ConcurrentHashMap;
import java.util.concurrent.ArrayBlockingQueue;
import java.util.concurrent.RejectedExecutionException;
import java.util.concurrent.ThreadPoolExecutor;

/**
 * Publishes a non-sensitive status line, then optionally hands the socket to
 * the authenticated encrypted-session layer. No control command is accepted
 * until that layer explicitly enables and verifies it.
 */
final class HostProtocolServer implements Closeable {
    private static final int PREFERRED_LOCAL_PORT = 38_473;
    interface SessionHandler {
        /**
         * @param rawOutput the buffered byte stream beneath {@code writer}.
         *                  A session that negotiates binary video frames
         *                  writes envelopes here after flushing the writer.
         */
        void handle(
                String firstLine,
                BufferedReader reader,
                BufferedWriter writer,
                OutputStream rawOutput
        ) throws IOException;
    }

    private final String publicId;
    private final boolean paired;
    private final SessionHandler sessionHandler;
    private final ExecutorService acceptExecutor = Executors.newSingleThreadExecutor();
    private final ThreadPoolExecutor clientExecutor = new ThreadPoolExecutor(
            4,
            4,
            0,
            TimeUnit.MILLISECONDS,
            new ArrayBlockingQueue<>(16),
            new ThreadPoolExecutor.AbortPolicy()
    );
    private final Set<Socket> activeClients = ConcurrentHashMap.newKeySet();
    private volatile ServerSocket serverSocket;

    HostProtocolServer(String publicId) {
        this(publicId, false, null);
    }

    HostProtocolServer(
            String publicId,
            boolean paired,
            SessionHandler sessionHandler
    ) {
        this.publicId = publicId;
        this.paired = paired;
        this.sessionHandler = sessionHandler;
    }

    synchronized int start() throws IOException {
        if (serverSocket != null) {
            return serverSocket.getLocalPort();
        }

        ServerSocket socket = new ServerSocket();
        socket.setReuseAddress(true);
        InetAddress ipv4Wildcard = InetAddress.getByName("0.0.0.0");
        try {
            socket.bind(new InetSocketAddress(ipv4Wildcard, PREFERRED_LOCAL_PORT));
        } catch (BindException preferredPortUnavailable) {
            socket.bind(new InetSocketAddress(ipv4Wildcard, 0));
        }
        serverSocket = socket;
        acceptExecutor.execute(this::acceptLoop);
        return socket.getLocalPort();
    }

    private void acceptLoop() {
        while (!Thread.currentThread().isInterrupted()) {
            ServerSocket listeningSocket = serverSocket;
            if (listeningSocket == null || listeningSocket.isClosed()) {
                return;
            }
            try {
                Socket client = listeningSocket.accept();
                activeClients.add(client);
                try {
                    clientExecutor.execute(() -> answerClient(client));
                } catch (RejectedExecutionException error) {
                    activeClients.remove(client);
                    client.close();
                }
            } catch (IOException error) {
                if (!listeningSocket.isClosed()) {
                    error.printStackTrace();
                }
                return;
            }
        }
    }

    private void answerClient(Socket client) {
        try (client;
             BufferedReader reader = new BufferedReader(new InputStreamReader(
                     client.getInputStream(),
                     StandardCharsets.UTF_8
             ));
             BufferedOutputStream rawOutput = new BufferedOutputStream(
                     client.getOutputStream()
             );
             BufferedWriter writer = new BufferedWriter(new OutputStreamWriter(
                     rawOutput,
                     StandardCharsets.UTF_8
             ))) {
            client.setSoTimeout(3_000);
            writer.write("{\"protocol\":1,\"device\":\"");
            writer.write(publicId);
            writer.write(paired
                    ? "\",\"state\":\"paired-ready\",\"commands\":false}\n"
                    : "\",\"state\":\"pairing-required\",\"commands\":false}\n");
            writer.flush();
            if (sessionHandler == null) {
                return;
            }
            String firstLine = readBoundedLine(reader);
            if (firstLine != null) {
                // The short timeout protects the unauthenticated handshake.
                // A verified session keeps a bounded read timeout only to
                // detect true half-open connections (lid close, Wi-Fi switch).
                // It must be several times the Mac keepalive period (2 s):
                // an equal value races the keepalive on a static screen and
                // tears down healthy sessions.
                client.setSoTimeout(15_000);
                // Enable TCP keep-alive so the OS sends periodic probes and
                // detects half-open connections after WiFi sleep or roaming.
                client.setKeepAlive(true);
                sessionHandler.handle(firstLine, reader, writer, rawOutput);
            }
        } catch (IOException ignored) {
            // A discovery probe may disconnect before reading the response.
        } catch (RuntimeException ignored) {
            // A defensive catch-all: an unexpected failure while serving one
            // client must never escape the pool thread and kill the process.
        } finally {
            activeClients.remove(client);
        }
    }

    private static String readBoundedLine(BufferedReader reader) throws IOException {
        StringBuilder result = new StringBuilder();
        while (result.length() < 16_384) {
            int value = reader.read();
            if (value < 0) {
                return result.length() == 0 ? null : result.toString();
            }
            if (value == '\n') {
                return result.toString();
            }
            result.append((char) value);
        }
        throw new IOException("client line too long");
    }

    @Override
    public synchronized void close() {
        ServerSocket socket = serverSocket;
        serverSocket = null;
        if (socket != null) {
            try {
                socket.close();
            } catch (IOException ignored) {
                // Closing an already-closed listener is harmless.
            }
        }
        for (Socket client : activeClients) {
            try {
                client.close();
            } catch (IOException ignored) {
                // Closing an already-closed client is harmless.
            }
        }
        activeClients.clear();
        acceptExecutor.shutdownNow();
        clientExecutor.shutdownNow();
        try {
            acceptExecutor.awaitTermination(500, TimeUnit.MILLISECONDS);
            clientExecutor.awaitTermination(500, TimeUnit.MILLISECONDS);
        } catch (InterruptedException error) {
            Thread.currentThread().interrupt();
        }
    }
}
