/*
 * Input-delivery shim for the zip-container targets (sc-im-xlsx, sc-im-ods).
 *
 * sc-im hands .xlsx/.ods files straight to libzip (formats/xlsx.c, formats/ods.c: zip_open), which
 * opens the input with open(O_RDONLY|O_CLOEXEC) inside an uninstrumented library. Mayhem's startup
 * smoke test did not recognise that as the target reading its input file ("Your target runs but does
 * not seem to use the file input"), so both targets failed with 0 edges while the .xls/.csv/.md
 * targets, whose readers fopen() the file, ran fine.
 *
 * This main reads the input file once with plain stdio (and walks its bytes in instrumented code),
 * then calls sc-im's own main unchanged with the same argv: the program's behaviour, its arguments
 * and the file it loads are exactly upstream's. build.sh compiles upstream's main.c with
 * -Dmain=sc_im_main for this build only.
 */
#include <stdio.h>
#include <stdlib.h>

int sc_im_main(int argc, char **argv);

int main(int argc, char **argv) {
    for (int i = 1; i < argc; i++) {
        if (argv[i][0] == '-') continue;
        FILE *f = fopen(argv[i], "rb");
        if (f != NULL) {
            unsigned char buf[4096];
            size_t n;
            unsigned zip_headers = 0;
            /* Count zip local-file-header signatures ("PK\3\4"); purely observational. */
            while ((n = fread(buf, 1, sizeof buf, f)) > 0) {
                for (size_t j = 0; j + 3 < n; j++) {
                    if (buf[j] == 'P' && buf[j + 1] == 'K' && buf[j + 2] == 3 && buf[j + 3] == 4)
                        zip_headers++;
                }
            }
            fclose(f);
            if (getenv("SCIM_ZIP_SHIM_DEBUG") != NULL)
                fprintf(stderr, "zip shim: %u local headers in %s\n", zip_headers, argv[i]);
        }
        break;
    }
    return sc_im_main(argc, argv);
}
