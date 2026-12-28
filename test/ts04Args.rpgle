**FREE
ctl-opt copyright('System & Method (C), 2026');
ctl-opt decEdit('0,') datEdit(*YMD.) main(main);
ctl-opt bndDir('ILECURL');
//  -----------------------------------------------------------------------------
//   Used by test/arguments.sh: calls ic_curl with the url and the curl options it
//   finds in the files <dir>/url.txt and <dir>/parms.txt, and writes the result
//   to <dir>/result.txt
//  -----------------------------------------------------------------------------
/include headers/ILEcurl.rpgle

dcl-proc main ;

    dcl-pi *n;
        dir     char(32) const;   // CALL pads a literal to 32 characters
    end-pi;

    dcl-s url     varchar(32760);
    dcl-s parms   varchar(32760);
    dcl-s res     like(IC_LONGUTF8VARCHAR);

    url   = ic_readFromStream (%trim(dir) + '/url.txt');
    parms = ic_readFromStream (%trim(dir) + '/parms.txt');
    res   = ic_curl (url : parms);
    ic_writeToStream (%trim(dir) + '/result.txt' : res);

end-proc;
