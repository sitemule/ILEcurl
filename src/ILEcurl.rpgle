**FREE      
// CMD:CRTRPGMOD 
ctl-opt copyright('System & Method (C), 2020');
ctl-opt decEdit('0,') datEdit(*YMD.) nomain;
ctl-opt bnddir('QC2LE');
    
//  -----------------------------------------------------------------------------
//   By     Date       PTF     Description
//   ------ ---------- ------- ---------------------------------------------------
//   NLI    22.03.2020         New program
//   -----------------------------------------------------------------------------
/include headers/ILEcurl.rpgle
/include headers/IFS.rpgle

// The command for the shell: the url and the parms are up to 32760 characters each, and one
// character can become five when it is quoted
dcl-s SHELL_CMD varchar(400000:4) template;

//  -----------------------------------------------------------------------------
//  Curl wrapper
//  -----------------------------------------------------------------------------
dcl-proc ic_curl export;

    dcl-pi ic_curl like(IC_LONGUTF8VARCHAR) rtnparm ;
        url    varchar(32760)   const options(*varsize);
        parms  varchar(32760) const options(*varsize:*nopass);
        datain   like(IC_LONGUTF8VARCHAR)  const options(*varsize:*nopass);    
    end-pi;


    // Need PASE for this trick
    Dcl-Pr Qp2Shell ExtPgm('QP2SHELL');
        parm1 char(256)   const options(*varsize);
        parm2 char(256)   const options(*varsize);
        parm3 char(65535) options(*varsize);
    End-Pr Qp2Shell;

    dcl-pr tmpnam  pointer extproc('_C_IFS_tmpnam');   
        name   char(256);                              
    end-pr;                                            

    dcl-s cmd       like(SHELL_CMD);
    dcl-s cmdText   char(65535) based(pCmdText);
    dcl-s inname    varchar(256);
    dcl-s outname   varchar(256);
    dcl-s errname   varchar(256);
    dcl-s inf       varchar(256);
    dcl-s outf      varchar(256);
    dcl-s errf      varchar(256);
    dcl-s tempf     varchar(256);
    dcl-s nameBuf   char(256);
    dcl-s result    like(IC_LONGUTF8VARCHAR);
    dcl-s data      like(IC_LONGUTF8VARCHAR);
    dcl-s at        char(1) ccsid(*UTF8) inz('@');

    // Build temp names for stream files
    tmpnam ( namebuf);                  
    tempf = %trim ( namebuf : x'0040'); 
    inname  = tempf + '_curl_in.txt';
    outname = tempf + '_curl_out.txt';
    errname = tempf + '_curl_err.txt';
    outf = '"' + outname  + '"';
    errf = '"' + errname + '"';
    inf  = '"' + at + inname  + '"';

    // The url and each word of the parms are one quoted argument for curl.
    // --url: the url is never taken as an option, even if it starts with -
    cmd = '/QOpenSys/pkgs/bin/curl --silent --show-error --url ';
    addUrl (cmd : url);

    if %parms() >= %parmnum(parms) ;
        addOptions (cmd : parms);
    endif;

    if %parms() >=  %parmnum(datain);
        data = datain;
        ic_writeToStream (inname : data);
        cmd += ' --data-binary ' + inf;
    endif;
    
    cmd += ' --output ' + outf;
    cmd += ' --stderr ' + errf; 
    cmd +=';setccsid 1208 ' + outf;
    cmd +=';setccsid 1208 ' + errf;
    cmd += x'00';
    pCmdText = %addr(cmd:*data);
    Qp2Shell (
        '/QOpenSys/usr/bin/sh' + x'00' :
        '-c'+ x'00' :
        cmdText
    );
    // Unpack the respons from IFS to a varchar
    result = ic_readFromStream (errname);
    if result > '';
        result = 'ERROR:' +result;
    else;
        result = ic_readFromStream (outname);
    endif;

    // Clean up
    unlink (inname);
    unlink (outname);
    unlink (errname);
    return result;

end-proc;
//  -----------------------------------------------------------------------------
//  Add one character inside a '...' argument: the shell takes everything in there as it is,
//  only a quote has to be written as '"'"' (end quote, a quoted quote, quote)
//  -----------------------------------------------------------------------------
dcl-proc addChar;

    dcl-pi *n;
        cmd     like(SHELL_CMD);
        c       char(1) const;
    end-pi;

    if c = '''';
        cmd += '''"''"''';
    else;
        cmd += c;
    endif;

end-proc;
//  -----------------------------------------------------------------------------
//  A backslash in "..." makes these an ordinary character: " $ ` and the backslash itself.
//  They (not the ") are variant characters: from unicode to the CCSID of the job
//  -----------------------------------------------------------------------------
dcl-proc isEscaped;

    dcl-pi *n ind;
        text    varchar(32760) const options(*varsize);
        i       int(10) const;
    end-pi;

    dcl-c BACKSLASH  u'005C';
    dcl-c DOLLAR     u'0024';
    dcl-c BACKTICK   u'0060';
    dcl-s follow     char(1);

    if i >= %len(text) or %subst(text:i:1) <> %char(BACKSLASH);
        return *off;
    endif;
    follow = %subst(text:i+1:1);
    return follow = '"' or follow = %char(BACKSLASH)
        or follow = %char(DOLLAR) or follow = %char(BACKTICK);

end-proc;
//  -----------------------------------------------------------------------------
//  Add the url as one argument. It has always been read as text in "...", so a backslash
//  before a $ is still removed - but nothing in it is expanded
//  -----------------------------------------------------------------------------
dcl-proc addUrl;

    dcl-pi *n;
        cmd     like(SHELL_CMD);
        url     varchar(32760) const options(*varsize);
    end-pi;

    dcl-s i     int(10);

    cmd += '''';
    i = 1;
    dow i <= %len(url) and %subst(url:i:1) <> x'00';
        if isEscaped (url : i);
            i += 1;
        endif;
        addChar (cmd : %subst(url:i:1));
        i += 1;
    enddo;
    cmd += ''' ';

end-proc;
//  -----------------------------------------------------------------------------
//  Add the curl options: split into words as the shell does it, each word is one argument:
//   - words are separated by blanks, tabs and line breaks
//   - '...' is taken as it is
//   - "..." too, but a backslash before " $ ` or a backslash is removed
//   - outside quotes a backslash makes the next character an ordinary one
//  Nothing is expanded or run: no variables, no ; | < > &
//  Note: the words are still options for curl - don't build them from untrusted input
//  -----------------------------------------------------------------------------
dcl-proc addOptions;

    dcl-pi *n;
        cmd     like(SHELL_CMD);
        options varchar(32760) const options(*varsize);
    end-pi;

    dcl-c BACKSLASH  u'005C';
    dcl-c SEPARATORS const(x'40050D1525');
    dcl-s i          int(10);
    dcl-s c          char(1);
    dcl-s bs         char(1);
    dcl-s quote      char(1);
    dcl-s inWord     ind;

    bs = %char(BACKSLASH);
    quote = ' ';
    inWord = *off;

    i = 1;
    dow i <= %len(options);
        c = %subst(options:i:1);
        if c = x'00';
            leave;
        endif;

        if quote = ' ' and %scan(c : SEPARATORS) > 0;
            if inWord;
                cmd += ''' ';
                inWord = *off;
            endif;
            i += 1;
            iter;
        endif;

        if not inWord;
            cmd += '''';
            inWord = *on;
        endif;

        select;
        when quote <> ' ' and c = quote;
            quote = ' ';
        when quote = '"' and isEscaped (options : i);
            i += 1;
            addChar (cmd : %subst(options:i:1));
        when quote <> ' ';
            addChar (cmd : c);
        when c = '''' or c = '"';
            quote = c;
        when c = bs;
            if i < %len(options);
                i += 1;
                addChar (cmd : %subst(options:i:1));
            endif;
        other;
            addChar (cmd : c);
        endsl;
        i += 1;
    enddo;

    if inWord;
        cmd += ''' ';
    endif;

end-proc;
//  -----------------------------------------------------------------------------
//  load a stream file into a string
//  -----------------------------------------------------------------------------
dcl-proc ic_readFromStream export;

    dcl-pi *n like(IC_LONGUTF8VARCHAR) rtnparm;
        fileName    varchar(256)   value;
    end-pi;

    dcl-ds bufds qualified;
        buf  like(IC_LONGUTF8VARCHAR);
        len  int(10) pos(1);
        data char(1048572) pos(5);
    end-ds;

    dcl-s f         pointer;

    f = fopen(fileName : 'rb,o_ccsid=1208' );
    bufds.len = fread (%addr(bufds.data): 1: %size(bufds.data) : f);
    fclose(f);
    return bufds.buf;

end-proc;
//  -----------------------------------------------------------------------------
//  load a stream file into a string
//  -----------------------------------------------------------------------------
dcl-proc ic_writeToStream export;

    dcl-pi *n;
        fileName    varchar(256)   value;
        inbuf       like(IC_LONGUTF8VARCHAR)  options(*varsize);    
    end-pi;

    dcl-s f         pointer;

    f = fopen(fileName : 'wb,o_ccsid=1208' );
    fwrite (%addr(inbuf:*DATA): 1: %len(inbuf) : f);
    fclose(f);

end-proc;
