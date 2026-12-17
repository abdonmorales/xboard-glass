/* Fixed configuration for the native macOS build. The drawing layer uses
   the GTK 3 interface provided by cocoa/shim. */
#ifndef GNU_XBOARD_CONFIG_H
#define GNU_XBOARD_CONFIG_H
#define API_USED_FOR_DRAWING_GUI 3
#define ATTENTION 1
#define AUTOTOOLS_CONFIGURATION "macos/build.sh"
#define HAVE_CFLOCALECOPYPREFERREDLANGUAGES 1
#define HAVE_CFPREFERENCESCOPYAPPVALUE 1
#define HAVE_DIRENT_H 1
#define HAVE_FCNTL_H 1
#define HAVE_FORK 1
#define HAVE_GETHOSTNAME 1
#define HAVE_GETTIMEOFDAY 1
#define HAVE_GRANTPT 1
#define HAVE_INTTYPES_H 1
#define HAVE_PTSNAME 1
#define HAVE_PWD_H 1
#define HAVE_RANDOM 1
#define HAVE_SETITIMER 1
#define HAVE_STDINT_H 1
#define HAVE_STDIO_H 1
#define HAVE_STDLIB_H 1
#define HAVE_STRDUP 1
#define HAVE_STRINGS_H 1
#define HAVE_STRING_H 1
#define HAVE_SYS_FILE_H 1
#define HAVE_SYS_IOCTL_H 1
#define HAVE_SYS_SOCKET_H 1
#define HAVE_SYS_STAT_H 1
#define HAVE_SYS_TIME_H 1
#define HAVE_SYS_TYPES_H 1
#define HAVE_SYS_WAIT_H 1
#define HAVE_UNISTD_H 1
#define HAVE_UNLOCKPT 1
#define HAVE_USLEEP 1
#define HAVE_VFORK 1
#define HAVE_WCHAR_H 1
#define HAVE_WORKING_FORK 1
#define HAVE_WORKING_VFORK 1
#define PACKAGE "xboard"
#define PACKAGE_BUGREPORT "bug-xboard@gnu.org"
#define PACKAGE_NAME "GNU XBoard"
#define PACKAGE_STRING "GNU XBoard 4.9.1"
#define PACKAGE_TARNAME "xboard"
#define PACKAGE_URL "https://www.gnu.org/software/xboard/"
#define PACKAGE_VERSION "4.9.1"
#define PTY_ITERATION DEFAULT_PTY_ITERATION
#define PTY_NAME_C_STR DEFAULT_PTY_NAME_C_STR
#define PTY_TTY_NAME_C_STR DEFAULT_PTY_TTY_NAME_C_STR
#define REMOTE_SHELL "rsh"
#define STDC_HEADERS 1
#define USE_PTYS 0
#define VERSION "4.9.1"
#define ZIPPY 0
#endif
