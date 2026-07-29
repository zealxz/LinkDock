on run
    set supportFolder to POSIX path of (path to application support from user domain)
    set launchScript to supportFolder & "远程手机连接/Launcher/launch.sh"
    do shell script "/bin/zsh " & quoted form of launchScript
end run
