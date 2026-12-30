#property strict
#property version "1.02"
#property description "VidarRiskManager 1.02 / DEMO. Diario local y SL/TP por autorizacion individual."
// Solo cuentas demo. Ninguna regla de estrategia, entrada ni cierre.
// La revisión final y la autorización se realizan desde el gráfico.
input long CUENTA=0;             // Login de la cuenta demo
input string SERVIDOR="";        // Nombre exacto del servidor demo
input bool GestionDemo=false;    // Permitir revisión y confirmación de cambios de SL/TP
input int DiasDiario=7;          // Días de servidor con el actual incluido (1 a 31)
string BASE="";
string sesion="";
int bloqueo=INVALID_HANDLE;
ulong pulso=0;

struct Foto
{
   bool posicion;
   ulong ticket;
   string simbolo;
   long identidad, creado, lado, modoTiempo, vence, llenado, magic, actualizado;
   double volumen, inicial, precio, limite, sl, tp;
};
struct Datos
{
   string id, tipo, simbolo, sl, tp;
   ulong ticket;
   string condicion, umbral, origenBE;
   bool posicion;
};
struct Reglas
{
   double bid, ask, paso, distancia, congelado;
   int digitos;
};

bool Identidad()
{
   return !IsStopped() && !MQLInfoInteger(MQL_TESTER) && !MQLInfoInteger(MQL_OPTIMIZATION)
       && AccountInfoInteger(ACCOUNT_LOGIN)==CUENTA && AccountInfoString(ACCOUNT_SERVER)==SERVIDOR
       && AccountInfoInteger(ACCOUNT_TRADE_MODE)==ACCOUNT_TRADE_MODE_DEMO;
}
bool Conectado() { return Identidad() && TerminalInfoInteger(TERMINAL_CONNECTED); }
bool Permisos()
{
   return GestionDemo && Conectado() && AccountInfoInteger(ACCOUNT_TRADE_ALLOWED) && AccountInfoInteger(ACCOUNT_TRADE_EXPERT)
       && TerminalInfoInteger(TERMINAL_TRADE_ALLOWED) && MQLInfoInteger(MQL_TRADE_ALLOWED);
}
bool Permitido(string s,string alfabeto,int minimo,int maximo)
{
   int n=StringLen(s);
   if(n<minimo || n>maximo) return false;
   for(int i=0;i<n;i++) if(StringFind(alfabeto,StringSubstr(s,i,1))<0) return false;
   return true;
}
bool Entero(string s,int n)
{
   return Permitido(s,"0123456789",1,n) && StringSubstr(s,0,1)!="0";
}
// No se acepta cero para quitar protecciones ni notación exponencial. "-" conserva ese nivel.
bool Nivel(string s,int digitos,double anterior,double &salida)
{
   if(s=="-") { salida=anterior; return true; }
   if(!Permitido(s,"0123456789.",1,22)) return false;
   int punto=StringFind(s,".");
   if(punto==0 || punto==StringLen(s)-1) return false;
   if(punto>0 && (StringFind(s,".",punto+1)>=0 || StringLen(s)-punto-1>digitos)) return false;
   if(StringLen(s)>1 && StringSubstr(s,0,1)=="0" && punto!=1) return false;
   salida=StringToDouble(s);
   return MathIsValidNumber(salida) && salida>0 && salida<1.0e10;
}
bool MismaBase(const Foto &a,const Foto &b)
{
   return a.posicion==b.posicion && a.ticket==b.ticket && a.simbolo==b.simbolo
      && a.identidad==b.identidad && a.creado==b.creado && a.lado==b.lado && a.magic==b.magic
      && a.volumen==b.volumen && a.inicial==b.inicial && a.precio==b.precio && a.limite==b.limite
      && a.modoTiempo==b.modoTiempo && a.vence==b.vence && a.llenado==b.llenado;
}
bool Igual(const Foto &a,const Foto &b)
{
   return MismaBase(a,b) && a.actualizado==b.actualizado && a.sl==b.sl && a.tp==b.tp;
}
bool Comprar(const Foto &a)
{
   if(a.posicion) return a.lado==POSITION_TYPE_BUY;
   return a.lado==ORDER_TYPE_BUY_LIMIT || a.lado==ORDER_TYPE_BUY_STOP || a.lado==ORDER_TYPE_BUY_STOP_LIMIT;
}
bool Paso(double p,double tick)
{
   return p==0 || (tick>0 && MathAbs(p-MathRound(p/tick)*tick)<=tick*0.000001);
}
// Validación común a la vista previa y al envío. No redondear un nivel por iniciativa propia.
string Validar(const Foto &a,const Reglas &g,const Datos &d,double &sl,double &tp,bool futuro=false)
{
   if(d.ticket!=a.ticket || d.posicion!=a.posicion || d.simbolo!=a.simbolo) return "TARGET_CHANGED";
   if(d.sl=="-" && d.tp=="-") return "EMPTY";
   if(g.paso<=0 || g.bid<=0 || g.ask<g.bid || g.distancia<0 || g.congelado<0) return "BAD_QUOTE";
   if(!Nivel(d.sl,g.digitos,a.sl,sl) || !Nivel(d.tp,g.digitos,a.tp,tp)) return "BAD_LEVEL";
   if(!Paso(sl,g.paso) || !Paso(tp,g.paso)) return "OFF_TICK";
   if(sl==a.sl && tp==a.tp) return "UNCHANGED";
   bool buy=Comprar(a);
   if(sl>0 && tp>0 && (buy ? sl>=tp : sl<=tp)) return "INVERTED_LEVELS";
   if(futuro && a.posicion) return "OK";
   double refp=buy ? g.bid : g.ask;
   if(!a.posicion)
   {
      if(g.congelado>0 && MathAbs(a.precio-(buy ? g.ask : g.bid))<=g.congelado) return "FROZEN_ENTRY";
      refp=(a.lado==ORDER_TYPE_BUY_STOP_LIMIT || a.lado==ORDER_TYPE_SELL_STOP_LIMIT) ? a.limite : a.precio;
   }
   if(refp<=0) return "BAD_REFERENCE";
   double ds=buy ? refp-sl : sl-refp;
   double dt=buy ? tp-refp : refp-tp;
   double eps=g.paso*0.000001;
   if(sl>0 && (ds<=eps || ds+eps<g.distancia)) return "BAD_SL_DISTANCE";
   if(tp>0 && (dt<=eps || dt+eps<g.distancia)) return "BAD_TP_DISTANCE";
   if(a.posicion && g.congelado>0)
   {
      if((sl>0 && ds<=g.congelado+eps) || (tp>0 && dt<=g.congelado+eps)) return "FROZEN_LEVEL";
      if((a.sl>0 && MathAbs(refp-a.sl)<=g.congelado+eps) || (a.tp>0 && MathAbs(refp-a.tp)<=g.congelado+eps)) return "FROZEN_CURRENT";
   }
   return "OK";
}
// Las únicas acciones permitidas. Las pendientes conservan todos los campos de entrada.
void Construir(const Foto &a,double sl,double tp,MqlTradeRequest &q)
{
   ZeroMemory(q);
   q.symbol=a.simbolo;
   q.sl=sl;
   q.tp=tp;
   q.magic=(ulong)a.magic;
   if(a.posicion)
   {
      q.action=TRADE_ACTION_SLTP;
      q.position=a.ticket;
   }
   else
   {
      q.action=TRADE_ACTION_MODIFY;
      q.order=a.ticket;
      q.price=a.precio;
      q.stoplimit=a.limite;
      q.type=(ENUM_ORDER_TYPE)a.lado;
      q.type_time=(ENUM_ORDER_TYPE_TIME)a.modoTiempo;
      q.expiration=(datetime)a.vence;
      q.type_filling=(ENUM_ORDER_TYPE_FILLING)a.llenado;
   }
}
bool Limitado(const Foto &a,double sl,double tp,const MqlTradeRequest &q)
{
   if(q.volume!=0 || q.position_by!=0 || q.symbol!=a.simbolo || q.sl!=sl || q.tp!=tp || q.magic!=(ulong)a.magic) return false;
   if((a.sl!=0 && sl<=0) || (a.tp!=0 && tp<=0)) return false;
   if(a.posicion) return q.action==TRADE_ACTION_SLTP && q.position==a.ticket && q.order==0;
   return q.action==TRADE_ACTION_MODIFY && q.order==a.ticket && q.position==0 && q.price==a.precio
       && q.stoplimit==a.limite && (long)q.type==a.lado && (long)q.type_time==a.modoTiempo
       && (long)q.expiration==a.vence && (long)q.type_filling==a.llenado;
}
// Lectura actual por ticket, incluso si hay varias posiciones sobre un símbolo.
bool Leer(const Datos &d,Foto &a)
{
   ZeroMemory(a);
   a.ticket=d.ticket;
   a.posicion=d.posicion;
   if(!Conectado() || a.ticket==0) return false;
   if(a.posicion)
   {
      if(!PositionSelectByTicket(a.ticket) || (ulong)PositionGetInteger(POSITION_TICKET)!=a.ticket) return false;
      a.simbolo=PositionGetString(POSITION_SYMBOL);
      a.identidad=PositionGetInteger(POSITION_IDENTIFIER);
      a.actualizado=PositionGetInteger(POSITION_TIME_UPDATE_MSC);
      a.creado=PositionGetInteger(POSITION_TIME_MSC);
      a.lado=PositionGetInteger(POSITION_TYPE);
      a.magic=PositionGetInteger(POSITION_MAGIC);
      a.volumen=PositionGetDouble(POSITION_VOLUME);
      a.precio=PositionGetDouble(POSITION_PRICE_OPEN);
      if(!PositionGetDouble(POSITION_SL,a.sl) || !PositionGetDouble(POSITION_TP,a.tp)) return false;
      if(a.identidad<=0 || (a.lado!=POSITION_TYPE_BUY && a.lado!=POSITION_TYPE_SELL)) return false;
   }
   else
   {
      if(!OrderSelect(a.ticket) || (ulong)OrderGetInteger(ORDER_TICKET)!=a.ticket || OrderGetInteger(ORDER_STATE)!=ORDER_STATE_PLACED) return false;
      a.simbolo=OrderGetString(ORDER_SYMBOL);
      a.creado=OrderGetInteger(ORDER_TIME_SETUP_MSC);
      a.lado=OrderGetInteger(ORDER_TYPE);
      if(a.lado!=ORDER_TYPE_BUY_LIMIT && a.lado!=ORDER_TYPE_SELL_LIMIT && a.lado!=ORDER_TYPE_BUY_STOP
         && a.lado!=ORDER_TYPE_SELL_STOP && a.lado!=ORDER_TYPE_BUY_STOP_LIMIT && a.lado!=ORDER_TYPE_SELL_STOP_LIMIT) return false;
      if(!OrderGetInteger(ORDER_TYPE_TIME,a.modoTiempo) || !OrderGetInteger(ORDER_TIME_EXPIRATION,a.vence)
         || !OrderGetInteger(ORDER_TYPE_FILLING,a.llenado) || !OrderGetInteger(ORDER_MAGIC,a.magic)) return false;
      a.volumen=OrderGetDouble(ORDER_VOLUME_CURRENT);
      a.inicial=OrderGetDouble(ORDER_VOLUME_INITIAL);
      if(a.volumen!=a.inicial) return false;
      if(!OrderGetDouble(ORDER_PRICE_OPEN,a.precio) || !OrderGetDouble(ORDER_PRICE_STOPLIMIT,a.limite)
         || !OrderGetDouble(ORDER_SL,a.sl) || !OrderGetDouble(ORDER_TP,a.tp)) return false;
   }
   return a.simbolo==d.simbolo && a.volumen>0 && a.precio>0 && a.creado>0 && Conectado();
}
bool Mercado(string simbolo,Reglas &g,bool fresca=true)
{
   MqlTick t={};
   long digs=0,stops=0,freeze=0;
   double pt=0;
   if(!SymbolInfoTick(simbolo,t) || t.time<=0 || (fresca && MathAbs((double)(TimeTradeServer()-t.time))>90)) return false;
   if(!SymbolInfoDouble(simbolo,SYMBOL_TRADE_TICK_SIZE,g.paso) || !SymbolInfoDouble(simbolo,SYMBOL_POINT,pt)
      || !SymbolInfoInteger(simbolo,SYMBOL_DIGITS,digs) || !SymbolInfoInteger(simbolo,SYMBOL_TRADE_STOPS_LEVEL,stops)
      || !SymbolInfoInteger(simbolo,SYMBOL_TRADE_FREEZE_LEVEL,freeze) || pt<=0 || digs<0 || digs>10) return false;
   g.bid=t.bid; g.ask=t.ask; g.digitos=(int)digs;
   g.distancia=pt*stops; g.congelado=pt*freeze;
   return true;
}
string Texto(double x,int dig) { return x==0 ? "sin fijar" : DoubleToString(x,dig); }
string Resumen(const Foto &a,double sl,double tp,int dig)
{
   return (a.posicion ? "POSICION " : "PENDIENTE ")+(string)a.ticket+" "+a.simbolo
      +(Comprar(a) ? " BUY" : " SELL")+"  "+DoubleToString(a.volumen,8)+" lotes"
      +"\nEntrada "+DoubleToString(a.precio,dig)
      +"\nSL    "+Texto(a.sl,dig)+"  ->  "+Texto(sl,dig)
      +"\nTP    "+Texto(a.tp,dig)+"  ->  "+Texto(tp,dig);
}
// Intercambio de archivos privados. Nunca se interpretan expresiones, código ni texto de chat.
bool Publicar(string nombre,string texto)
{
   string temporal=nombre+".tmp";
   int f=FileOpen(temporal,FILE_WRITE|FILE_BIN|FILE_ANSI,0,CP_UTF8);
   if(f==INVALID_HANDLE) return false;
   bool ok=(int)FileWriteString(f,texto)==StringLen(texto);
   FileFlush(f); FileClose(f);
   return ok && FileMove(temporal,0,nombre,FILE_REWRITE);
}
string Indicadores()
{
   return (string)(int)Conectado()+"|"+(string)(int)AccountInfoInteger(ACCOUNT_TRADE_ALLOWED)
      +"|"+(string)(int)AccountInfoInteger(ACCOUNT_TRADE_EXPERT)+"|"+(string)(int)TerminalInfoInteger(TERMINAL_TRADE_ALLOWED)
      +"|"+(string)(int)MQLInfoInteger(MQL_TRADE_ALLOWED)+"|"+(string)(int)GestionDemo;
}
void Estado(string estado)
{
   string s="VRM1|"+sesion+"|"+(string)((long)TimeGMT())+"|"+(string)CUENTA+"|"+SERVIDOR+"|"+estado+"|"+Indicadores();
   if(Publicar(BASE+"state.txt",s)) pulso=GetTickCount64();
}
string LeerArchivo(string archivo)
{
   int f=FileOpen(archivo,FILE_READ|FILE_BIN|FILE_ANSI,0,CP_UTF8);
   if(f==INVALID_HANDLE) return "";
   ulong n=FileSize(f);
   string s="";
   if(n>0 && n<=1024) s=FileReadString(f,(int)n);
   FileClose(f);
   return (int)n==StringLen(s) ? s : "";
}
// Huella de la instrucción y de la operación. La autorización se conserva por separado en MT5.
string Huella(string texto)
{
   uchar bytes[], clave[], hash[], b64[];
   int n=StringToCharArray(texto,bytes,0,WHOLE_ARRAY,CP_UTF8);
   if(n<2 || ArrayResize(bytes,n-1)!=n-1) return "";
   if(CryptEncode(CRYPT_HASH_SHA256,bytes,clave,hash)!=32) return "";
   if(CryptEncode(CRYPT_BASE64,hash,clave,b64)!=44) return "";
   return CharArrayToString(b64,0,44,CP_UTF8);
}
string BaseFoto(const Foto &a)
{
   return Huella((string)a.ticket+"|"+a.simbolo+"|"+(string)a.identidad+"|"+(string)a.creado+"|"
      +(string)a.lado+"|"+(string)a.modoTiempo+"|"+(string)a.vence+"|"+(string)a.llenado+"|"
      +(string)a.magic+"|"+(string)a.actualizado+"|"+DoubleToString(a.volumen,12)+"|"
      +DoubleToString(a.inicial,12)+"|"+DoubleToString(a.precio,12)+"|"+DoubleToString(a.limite,12)+"|"
      +DoubleToString(a.sl,12)+"|"+DoubleToString(a.tp,12));
}
bool CondicionValida(const Datos &d,const Reglas &g)
{
   if(d.condicion=="NOW") return d.umbral=="-";
   if(d.condicion!="BID_GE" && d.condicion!="BID_LE" && d.condicion!="ASK_GE" && d.condicion!="ASK_LE") return false;
   double precio=0;
   return d.umbral!="-" && Nivel(d.umbral,g.digitos,0,precio) && Paso(precio,g.paso);
}
bool Cumple(const Datos &d,const Reglas &g)
{
   if(d.condicion=="NOW") return true;
   if(!CondicionValida(d,g)) return false;
   double precio=StringSubstr(d.condicion,0,3)=="BID" ? g.bid : g.ask;
   return StringSubstr(d.condicion,4,2)=="GE" ? precio>=StringToDouble(d.umbral) : precio<=StringToDouble(d.umbral);
}
string Cuando(const Datos &d)
{
   if(d.condicion=="NOW") return "Inmediato tras confirmar";
   return StringSubstr(d.condicion,0,3)+(StringSubstr(d.condicion,4,2)=="GE" ? " >= " : " <= ")+d.umbral;
}
bool Analizar(string s,Datos &d,bool anterior)
{
   string p[];
   int campos=StringSplit(s,'|',p);
   bool esBE=(campos==14 && p[5]=="BE_PROPOSE");
   if(esBE && (!Permitido(p[13],"abcdef0123456789",24,24) || p[13]==p[2] || p[6]!="P" || p[10]!="-"
      || (p[11]!="BID_GE" && p[11]!="ASK_LE"))) return false;
   if((campos!=13 && !esBE) || p[0]!="VRM1" || (!anterior && p[1]!=sesion)
      || !Permitido(p[2],"abcdef0123456789",24,24) || p[3]!=(string)CUENTA || p[4]!=SERVIDOR
      || (!esBE && p[5]!="PROPOSE" && p[5]!="REVIEW") || (p[6]!="P" && p[6]!="O")
      || !Entero(p[7],18) || !Permitido(p[8],"ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789_-.#+",1,40)) return false;
   d.id=p[2]; d.tipo=esBE ? "PROPOSE" : p[5]; d.posicion=p[6]=="P";
   d.origenBE="";
   if(esBE) d.origenBE=p[13];
   d.ticket=(ulong)StringToInteger(p[7]);
   d.simbolo=p[8]; d.sl=p[9]; d.tp=p[10]; d.condicion=p[11]; d.umbral=p[12];
   return (string)d.ticket==p[7];
}
struct Plan
{
   Datos d;
   string foto, clave, valores, original;
   bool armado;
};
Plan lista[16];
int elegido=-1,revision=-1;
string nota="Esperando propuestas de Vidar.";
bool revisar=true;
string R(string id) { return BASE+id; }
bool Recibo(string id,string codigo,string valores="")
{
   Print("VRM ",id," ",codigo);
   return Publicar(R(id)+".reply","VRM1|"+id+"|"+codigo+"|"+(string)((long)TimeGMT())+"|"+valores);
}
int Sitio(const Datos &d)
{
   int libre=-1;
   for(int i=0;i<16;i++)
   {
      if(lista[i].d.id=="") { if(libre<0) libre=i; continue; }
      if(lista[i].d.ticket==d.ticket && lista[i].d.posicion==d.posicion) return -2;
   }
   return libre;
}
int Siguiente(int desde)
{
   for(int k=1;k<=16;k++)
   {
      int i=(desde+k+16)%16;
      if(lista[i].d.id!="") return i;
   }
   return -1;
}
bool Autorizado(int i)
{
   double valor=0;
   return lista[i].armado && GlobalVariableGet(lista[i].clave,valor) && valor==1.0;
}
string Valores(const Foto &a,double sl,double tp,int dig)
{
   return DoubleToString(a.sl,dig)+"|"+DoubleToString(a.tp,dig)+"|"+DoubleToString(sl,dig)+"|"+DoubleToString(tp,dig);
}
// BE. La lectura se hace al pedir la vista previa, sin sondeo externo.
string TicketUnico(string simbolo,ulong &ticket)
{
   ticket=0;
   int n=PositionsTotal();
   for(int i=0;i<n;i++)
   {
      ulong actual=PositionGetTicket(i);
      string nombre="";
      if(actual==0 || !PositionGetString(POSITION_SYMBOL,nombre) || nombre=="") return "BE_UNSTABLE";
      if(nombre!=simbolo) continue;
      if(ticket!=0) return "BE_AMBIGUOUS";
      ticket=actual;
   }
   if(n!=PositionsTotal() || !Conectado()) return "BE_UNSTABLE";
   return ticket>0 ? "OK" : "BE_NO_POSITION";
}
// Solo entrada exacta. La condición nunca es inmediata. Se conserva el TP incluso si vale cero.
string ResolverBE(string simbolo,string umbral,Datos &d,Foto &a,string &detalle)
{
   detalle="";
   if(!Conectado() || !Permitido(simbolo,"ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789_-.#+",1,40)) return "BE_INVALID";
   d.posicion=true; d.simbolo=simbolo; d.tp="-"; d.umbral=umbral;
   string r=TicketUnico(simbolo,d.ticket);
   if(r!="OK") return r;
   Reglas g={};
   if(!Leer(d,a) || !Mercado(simbolo,g) || g.digitos<0 || g.digitos>10) return "BE_UNSTABLE";
   bool buy=Comprar(a);
   d.condicion=buy ? "BID_GE" : "ASK_LE";
   d.sl=DoubleToString(a.precio,g.digitos);
   if(!CondicionValida(d,g) || !Paso(a.precio,g.paso) || StringToDouble(d.sl)!=a.precio) return "BE_BAD_LEVEL";
   double sl=0,tp=0;
   if(a.sl>0 && (buy ? a.sl>=a.precio : a.sl<=a.precio)) return "BE_ALREADY_PROTECTED";
   if(Cumple(d,g)) return "BE_REACHED";
   // Verificar la distancia al umbral sin sustituir el precio de referencia del mercado real.
   double precio=StringToDouble(umbral);
   Reglas enUmbral=g;
   if(buy) { enUmbral.bid=precio; enUmbral.ask=precio+(g.ask-g.bid); }
   else { enUmbral.ask=precio; enUmbral.bid=precio-(g.ask-g.bid); }
   if(Validar(a,enUmbral,d,sl,tp,false)!="OK" || sl!=a.precio || tp!=a.tp) return "BE_BAD_LEVEL";
   ulong otra=0;
   Foto finalBE={};
   if(TicketUnico(simbolo,otra)!="OK" || otra!=d.ticket || !Leer(d,finalBE) || !Igual(a,finalBE)) return "BE_UNSTABLE";
   string foto=BaseFoto(a);
   if(foto=="") return "BE_UNSTABLE";
   detalle=(string)d.ticket+"|"+simbolo+"|"+d.condicion+"|"+umbral+"|"+d.sl+"|"
      +DoubleToString(a.sl,g.digitos)+"|"+DoubleToString(a.tp,g.digitos)+"|"+foto;
   return "BE_PREVIEW";
}
// El ID de vista designa una única lectura de esta sesión. Solo usar una vez.
bool RevisarBE(const Datos &d,const Foto &actual)
{
   string raiz=R(d.origenBE);
   string solicitud="VRM1|"+sesion+"|"+d.origenBE+"|"+(string)CUENTA+"|"+SERVIDOR
      +"|BE_REVIEW|P|-|"+d.simbolo+"|-|-|AUTO|"+d.umbral;
   if(LeerArchivo(raiz+".used")!=solicitud) return false;
   Datos nuevo={};
   Foto a={};
   string detalle="";
   if(ResolverBE(d.simbolo,d.umbral,nuevo,a,detalle)!="BE_PREVIEW" || !Igual(actual,a)
      || d.ticket!=nuevo.ticket || d.condicion!=nuevo.condicion || d.sl!=nuevo.sl || d.tp!="-") return false;
   string recibo=LeerArchivo(raiz+".reply");
   string prefijo="VRM1|"+d.origenBE+"|BE_PREVIEW|";
   int n=StringLen(prefijo);
   if(StringLen(recibo)!=n+11+StringLen(detalle) || StringFind(recibo,prefijo)!=0 || !Entero(StringSubstr(recibo,n,10),10)
      || StringSubstr(recibo,n+10)!="|"+detalle) return false;
   return FileMove(raiz+".used",0,raiz+".be_checked",0);
}
// El fichero de propuesta por sí solo no autoriza el envío.
string Agregar(string linea,const Datos &d,string &detalle,string previa="")
{
   Foto a={};
   Reglas g={};
   if(!Leer(d,a)) return "TARGET_UNAVAILABLE";
   bool futuro=d.condicion!="NOW";
   if(!Mercado(a.simbolo,g,!futuro) || !CondicionValida(d,g)) return "BAD_CONDITION_OR_QUOTE";
   double sl=0,tp=0;
   string v=Validar(a,g,d,sl,tp,futuro);
   if(v!="OK") return v;
   detalle=Valores(a,sl,tp,g.digitos);
   if(d.tipo=="REVIEW") return "PREVIEW";
   if(d.tipo!="PROPOSE") return "INVALID";
   int i=Sitio(d);
   if(i<0) return i==-2 ? "DUPLICATE_TARGET" : "FULL";
   string foto=BaseFoto(a);
   if(foto=="" || (previa!="" && previa!=foto)) return "STALE_TARGET";
   string datos=linea+"|"+foto;
   string sello=Huella(datos);
   if(sello=="") return "NO_DIGEST";
   if(previa=="" && d.origenBE!="" && !RevisarBE(d,a)) return "BE_STALE_PREVIEW";
   if(previa=="" && !Publicar(R(d.id)+".plan",datos)) return "WRITE_FAILED";
   lista[i].d=d;
   lista[i].foto=foto;
   lista[i].clave="VRMD102."+sello;
   lista[i].valores=detalle;
   lista[i].original=datos;
   lista[i].armado=false;
   double permiso=0;
   if(previa!="" && d.condicion!="NOW" && GlobalVariableGet(lista[i].clave,permiso) && permiso==1.0)
      lista[i].armado=true;
   if(elegido<0) elegido=i;
   return lista[i].armado ? "ARMED" : "AWAITING_OPERATOR";
}
// Consumir antes de enviar. Un error o un reinicio nunca provoca un segundo intento.
bool Consumir(int i)
{
   string raiz=R(lista[i].d.id);
   if(!Autorizado(i) || LeerArchivo(raiz+".plan")!=lista[i].original) return false;
   if(!GlobalVariableSetOnCondition(lista[i].clave,0,1.0)) return false;
   GlobalVariablesFlush();
   lista[i].armado=false;
   if(!FileMove(raiz+".plan",0,raiz+".spent",0)) return false;
   return Recibo(lista[i].d.id,"ATTEMPT_RESERVED",lista[i].valores);
}
string Ejecutar(const Datos &d,const Foto &a,const Reglas &g,double sl,double tp,string &detalle)
{
   if(!Permisos() || d.tipo!="PROPOSE" || !Cumple(d,g)) return "NOT_AUTHORIZED";

   Foto b={};
   if(!Leer(d,b) || !Igual(a,b)) return "STALE_TARGET";
   Reglas nueva={};
   if(!Mercado(a.simbolo,nueva) || nueva.digitos!=g.digitos || nueva.paso!=g.paso) return "STALE_QUOTE";
   double ns=0,nt=0;
   string v=Validar(b,nueva,d,ns,nt);
   if(v!="OK" || ns!=sl || nt!=tp) return "STALE_LEVELS";
   MqlTradeRequest q={};
   Construir(b,sl,tp,q);
   if(!Limitado(b,sl,tp,q)) return "SCOPE_REJECTED";
   MqlTradeCheckResult check={};
   if(!OrderCheck(q,check) || (check.retcode!=0 && check.retcode!=TRADE_RETCODE_DONE))
      return "CHECK_"+(string)check.retcode;
   Foto finalAntes={};
   if(!Leer(d,finalAntes) || !Igual(a,finalAntes) || !Limitado(finalAntes,sl,tp,q)) return "STALE_TARGET";
   if(!Mercado(a.simbolo,nueva) || Validar(finalAntes,nueva,d,ns,nt)!="OK" || ns!=sl || nt!=tp) return "STALE_LEVELS";
   if(!Permisos() || !Cumple(d,nueva)) return "CONDITION_CHANGED";
   MqlTradeResult resultado={};
   // Único punto de envío, sin bucle de reintento.
   bool enviado=OrderSend(q,resultado);
   detalle+="|"+(string)resultado.retcode+"|"+(string)resultado.retcode_external;
   if(!enviado || resultado.retcode!=TRADE_RETCODE_DONE || resultado.retcode_external!=0) return "NOT_CONFIRMED";
   for(int i=0;i<15 && Conectado();i++)
   {
      Foto despues={};
      if(Leer(d,despues) && MismaBase(a,despues) && MathAbs(despues.sl-sl)<g.paso*0.000001
         && MathAbs(despues.tp-tp)<g.paso*0.000001) return "VERIFIED";
      Sleep(100);
   }
   return "NOT_CONFIRMED";
}
const string UI="VidarDemo102.";
void Etiqueta(string nombre,string texto,int y,color tinta,int tam=10)
{
   string obj=UI+nombre;
   ObjectCreate(0,obj,OBJ_LABEL,0,0,0);
   ObjectSetInteger(0,obj,OBJPROP_XDISTANCE,23);
   ObjectSetInteger(0,obj,OBJPROP_YDISTANCE,y);
   ObjectSetInteger(0,obj,OBJPROP_COLOR,tinta);
   ObjectSetInteger(0,obj,OBJPROP_FONTSIZE,tam);
   ObjectSetInteger(0,obj,OBJPROP_SELECTABLE,false);
   ObjectSetString(0,obj,OBJPROP_FONT,"Arial");
   ObjectSetString(0,obj,OBJPROP_TEXT,texto);
}
void Boton(string nombre,string texto,int x,int ancho,color fondo)
{
   string obj=UI+nombre;
   ObjectCreate(0,obj,OBJ_BUTTON,0,0,0);
   ObjectSetInteger(0,obj,OBJPROP_XDISTANCE,x);
   ObjectSetInteger(0,obj,OBJPROP_YDISTANCE,229);
   ObjectSetInteger(0,obj,OBJPROP_XSIZE,ancho);
   ObjectSetInteger(0,obj,OBJPROP_YSIZE,32);
   ObjectSetInteger(0,obj,OBJPROP_COLOR,clrWhite);
   ObjectSetInteger(0,obj,OBJPROP_BGCOLOR,fondo);
   ObjectSetInteger(0,obj,OBJPROP_BORDER_COLOR,clrSlateGray);
   ObjectSetInteger(0,obj,OBJPROP_FONTSIZE,10);
   ObjectSetInteger(0,obj,OBJPROP_STATE,false);
   ObjectSetInteger(0,obj,OBJPROP_ZORDER,20);
   ObjectSetString(0,obj,OBJPROP_TEXT,texto);
}
// Lectura del historial del servidor. Nunca entrega datos al canal de propuestas.
bool diarioPorLeer=true, diarioConexion=false;
datetime diarioSiguiente=0, diarioHoy=0;
ulong diarioTurno=0,diarioError=0,diarioControl=0;
bool diarioRojo=false;
string diarioMensaje="Diario  /  esperando historial MT5";
datetime DIARIO_BASE=0;
string FICHERO="";
bool pendiente=true, conectado=false;
string permisos="", cambios="";
ulong ultima=0, secuencia=0;
int totalCambios=0;

bool Cuenta()
{
   return !MQLInfoInteger(MQL_TESTER) && !MQLInfoInteger(MQL_OPTIMIZATION)
       && AccountInfoInteger(ACCOUNT_LOGIN)==CUENTA
       && AccountInfoString(ACCOUNT_SERVER)==SERVIDOR
       && AccountInfoInteger(ACCOUNT_TRADE_MODE)==ACCOUNT_TRADE_MODE_DEMO;
}
bool EnLinea() { return TerminalInfoInteger(TERMINAL_CONNECTED)!=0; }
string B(long valor) { return valor!=0 ? "true" : "false"; }
string N(double valor) { return DoubleToString(valor,10); }
string DPermisos()
{
   return "\"ACCOUNT_TRADE_ALLOWED\":"+B(AccountInfoInteger(ACCOUNT_TRADE_ALLOWED))
      +",\"ACCOUNT_TRADE_EXPERT\":"+B(AccountInfoInteger(ACCOUNT_TRADE_EXPERT))
      +",\"TERMINAL_TRADE_ALLOWED\":"+B(TerminalInfoInteger(TERMINAL_TRADE_ALLOWED))
      +",\"MQL_TRADE_ALLOWED\":"+B(MQLInfoInteger(MQL_TRADE_ALLOWED));
}
// Solo se publican símbolos, identificadores, cantidades y niveles. Sin comentarios libres.
string Fila(ulong id,string simbolo,string tipo,string estado,double volumen,
            double precio,double sl,double tp)
{
   StringReplace(simbolo,"\\","\\\\");
   StringReplace(simbolo,"\"","\\\"");
   return "{\"id\":\""+(string)id+"\",\"symbol\":\""+simbolo+"\",\"type\":\""+tipo
      +"\",\"state\":\""+estado+"\",\"volume\":"+N(volumen)+",\"price\":"+N(precio)
      +",\"sl\":"+N(sl)+",\"tp\":"+N(tp)+"}";
}
// Tras una variación, recoger la exposición y las protecciones desde el terminal.
bool Exposicion(string &datos)
{
   int no=OrdersTotal(), np=PositionsTotal();
   string ordenes="", posiciones="";
   for(int i=0;i<no;i++)
   {
      ulong id=OrderGetTicket(i);
      if(id==0) return false;
      if(i>0) ordenes+=",";
      ordenes+=Fila(id,OrderGetString(ORDER_SYMBOL),EnumToString((ENUM_ORDER_TYPE)OrderGetInteger(ORDER_TYPE)),
         EnumToString((ENUM_ORDER_STATE)OrderGetInteger(ORDER_STATE)),OrderGetDouble(ORDER_VOLUME_CURRENT),
         OrderGetDouble(ORDER_PRICE_OPEN),OrderGetDouble(ORDER_SL),OrderGetDouble(ORDER_TP));
   }
   for(int i=0;i<np;i++)
   {
      ulong id=PositionGetTicket(i);
      if(id==0) return false;
      if(i>0) posiciones+=",";
      posiciones+=Fila(id,PositionGetString(POSITION_SYMBOL),
         EnumToString((ENUM_POSITION_TYPE)PositionGetInteger(POSITION_TYPE)),"OPEN",
         PositionGetDouble(POSITION_VOLUME),PositionGetDouble(POSITION_PRICE_OPEN),
         PositionGetDouble(POSITION_SL),PositionGetDouble(POSITION_TP));
   }
   datos=",\"orders\":["+ordenes+"],\"positions\":["+posiciones+"]"
      +",\"count\":"+(string)totalCambios+",\"changes\":["+cambios+"]";
   return no==OrdersTotal() && np==PositionsTotal();
}
// Un único destino local en MQL5/Files. Los archivos operativos deben permanecer privados.
bool Emitir(string clase,string extra,bool online,string flags)
{
   if(!Cuenta() || online!=EnLinea()) return false;
   string linea="{\"source\":\"vidar-demo-102\",\"login\":\""+(string)CUENTA+"\",\"server\":"+DTexto(SERVIDOR)+","
      +"\"mode\":\"ACCOUNT_TRADE_MODE_DEMO\",\"kind\":\""+clase+"\",\"session\":\""+sesion
      +"\",\"seq\":"+(string)(secuencia+1)+",\"utc\":"+(string)((long)TimeGMT())+",\"connected\":"+B(online)
      +",\"permissions\":{"+flags+"}"+extra+"}\r\n";
   int f=FileOpen(FICHERO,FILE_READ|FILE_WRITE|FILE_TXT|FILE_ANSI|FILE_SHARE_READ,0,CP_UTF8);
   if(f==INVALID_HANDLE) { Print("Vidar. Error de archivo ",GetLastError()); return false; }
   bool ok=FileSeek(f,0,SEEK_END) && (int)FileWriteString(f,linea)==StringLen(linea);
   FileFlush(f);
   FileClose(f);
   if(ok) { secuencia++; ultima=GetTickCount64(); permisos=flags; conectado=online; }
   return ok;
}
// Se agrupan los cambios del mismo segundo. Hasta 64 referencias por lote.
void OnTradeTransaction(const MqlTradeTransaction &t,const MqlTradeRequest &peticion,const MqlTradeResult &resultado)
{
   if(!Cuenta() || t.type==TRADE_TRANSACTION_REQUEST) return;
   pendiente=true;
   diarioPorLeer=true;
   totalCambios++;
   if(totalCambios>64) return;
   if(cambios!="") cambios+=",";
   cambios+="{\"type\":"+(string)((int)t.type)+",\"order\":\""+(string)t.order
      +"\",\"deal\":\""+(string)t.deal+"\",\"position\":\""+(string)t.position+"\"}";
}
// El temporizador agrupa eventos. Sin cambios solo se escribe una señal de vida cada 30 s.
void DExposicion()
{
   if(!Cuenta()) return;
   bool online=EnLinea();
   string flags=DPermisos();
   if(online!=conectado || flags!=permisos) pendiente=true;
   if(online && pendiente)
   {
      string datos="";
      if(Exposicion(datos) && Emitir("exposure",datos,true,flags))
      { pendiente=false; cambios=""; totalCambios=0; }
   }
   else if(secuencia==0 || online!=conectado || flags!=permisos || GetTickCount64()-ultima>=30000)
      Emitir("health","",online,flags);
}
void DiarioAviso(string texto,bool error)
{
   if(diarioMensaje==texto) return;
   diarioMensaje=texto; diarioRojo=error;
   Etiqueta("diario",diarioMensaje,282,error ? clrOrange : clrAquamarine,9);
   ChartRedraw();
}
string DTexto(string texto)
{
   StringReplace(texto,"\\","\\\\");
   StringReplace(texto,"\"","\\\"");
   return "\""+texto+"\"";
}
bool DDeal(ulong id,string &fila)
{
   ResetLastError();
   long pos=HistoryDealGetInteger(id,DEAL_POSITION_ID);
   long orden=HistoryDealGetInteger(id,DEAL_ORDER);
   long hora=HistoryDealGetInteger(id,DEAL_TIME_MSC);
   long tipo=HistoryDealGetInteger(id,DEAL_TYPE);
   long entrada=HistoryDealGetInteger(id,DEAL_ENTRY);
   long razon=HistoryDealGetInteger(id,DEAL_REASON);
   string simbolo=HistoryDealGetString(id,DEAL_SYMBOL);
   double volumen=HistoryDealGetDouble(id,DEAL_VOLUME);
   double precio=HistoryDealGetDouble(id,DEAL_PRICE);
   double beneficio=HistoryDealGetDouble(id,DEAL_PROFIT);
   double comision=HistoryDealGetDouble(id,DEAL_COMMISSION);
   double swap=HistoryDealGetDouble(id,DEAL_SWAP);
   double tarifa=HistoryDealGetDouble(id,DEAL_FEE);
   double sl=HistoryDealGetDouble(id,DEAL_SL);
   double tp=HistoryDealGetDouble(id,DEAL_TP);
   if(GetLastError()!=0 || id==0 || hora<=0) return false;
   fila="{\"ticket\":\""+(string)id+"\",\"position\":\""+(string)pos+"\",\"order\":\""+(string)orden
      +"\",\"time_msc\":"+(string)hora+",\"symbol\":"+DTexto(simbolo)
      +",\"type\":"+DTexto(EnumToString((ENUM_DEAL_TYPE)tipo))+",\"entry\":"+DTexto(EnumToString((ENUM_DEAL_ENTRY)entrada))
      +",\"reason\":"+DTexto(EnumToString((ENUM_DEAL_REASON)razon))
      +",\"volume\":"+N(volumen)+",\"price\":"+N(precio)+",\"profit\":"+N(beneficio)
      +",\"commission\":"+N(comision)+",\"swap\":"+N(swap)+",\"fee\":"+N(tarifa)
      +",\"sl\":"+N(sl)+",\"tp\":"+N(tp)+"}";
   return true;
}
bool DOrden(ulong id,string &fila)
{
   ResetLastError();
   long pos=HistoryOrderGetInteger(id,ORDER_POSITION_ID);
   long alta=HistoryOrderGetInteger(id,ORDER_TIME_SETUP_MSC);
   long fin=HistoryOrderGetInteger(id,ORDER_TIME_DONE_MSC);
   long tipo=HistoryOrderGetInteger(id,ORDER_TYPE);
   long estado=HistoryOrderGetInteger(id,ORDER_STATE);
   string simbolo=HistoryOrderGetString(id,ORDER_SYMBOL);
   double inicial=HistoryOrderGetDouble(id,ORDER_VOLUME_INITIAL);
   double resto=HistoryOrderGetDouble(id,ORDER_VOLUME_CURRENT);
   double precio=HistoryOrderGetDouble(id,ORDER_PRICE_OPEN);
   double sl=HistoryOrderGetDouble(id,ORDER_SL);
   double tp=HistoryOrderGetDouble(id,ORDER_TP);
   if(id==0 || GetLastError()!=0 || alta<=0 || fin<=0) return false;
   fila="{\"ticket\":\""+(string)id+"\",\"position\":\""+(string)pos
      +"\",\"setup_msc\":"+(string)alta+",\"done_msc\":"+(string)fin+",\"symbol\":"+DTexto(simbolo)
      +",\"type\":"+DTexto(EnumToString((ENUM_ORDER_TYPE)tipo))+",\"state\":"+DTexto(EnumToString((ENUM_ORDER_STATE)estado))
      +",\"initial\":"+N(inicial)+",\"remaining\":"+N(resto)+",\"price\":"+N(precio)
      +",\"sl\":"+N(sl)+",\"tp\":"+N(tp)+"}";
   return true;
}
bool DAbiertas(string &filas)
{
   int n=PositionsTotal();
   filas="";
   for(int i=0;i<n;i++)
   {
      ResetLastError();
      ulong ticket=PositionGetTicket(i);
      long id=PositionGetInteger(POSITION_IDENTIFIER);
      long alta=PositionGetInteger(POSITION_TIME_MSC);
      string simbolo=PositionGetString(POSITION_SYMBOL);
      long lado=PositionGetInteger(POSITION_TYPE);
      double volumen=PositionGetDouble(POSITION_VOLUME);
      double precio=PositionGetDouble(POSITION_PRICE_OPEN);
      double sl=PositionGetDouble(POSITION_SL);
      double tp=PositionGetDouble(POSITION_TP);
      if(GetLastError()!=0 || id<=0 || ticket==0 || alta<=0 || volumen<=0) return false;
      if(i!=0) filas+=",";
      filas+="{\"ticket\":\""+(string)ticket+"\",\"position\":\""+(string)id+"\",\"time_msc\":"+(string)alta
         +",\"symbol\":"+DTexto(simbolo)+",\"type\":"+DTexto(EnumToString((ENUM_POSITION_TYPE)lado))
         +",\"volume\":"+N(volumen)+",\"price\":"+N(precio)+",\"sl\":"+N(sl)+",\"tp\":"+N(tp)+"}";
   }
   return n==PositionsTotal();
}
// Un dia de servidor por turno. Conservar ejecuciones y costes de forma separada.
bool DHistoria(datetime desde,datetime hasta,datetime servidor)
{
   string abiertas="",finales="",deals="",ordenes="",fila="";
   if(!Conectado() || !DAbiertas(abiertas) || !HistorySelect(desde,hasta)) return false;
   int nd=HistoryDealsTotal(), no=HistoryOrdersTotal();
   if(nd<0 || no<0 || nd+no>260) return false;
   for(int i=0;i<nd;i++)
   {
      if(!DDeal(HistoryDealGetTicket(i),fila)) return false;
      if(i!=0) deals+=",";
      deals+=fila;
   }
   for(int j=0;j<no;j++)
   {
      if(!DOrden(HistoryOrderGetTicket(j),fila)) return false;
      if(j!=0) ordenes+=",";
      ordenes+=fila;
   }
   if(nd!=HistoryDealsTotal() || no!=HistoryOrdersTotal() || !DAbiertas(finales) || finales!=abiertas || !Conectado()) return false;
   string moneda=AccountInfoString(ACCOUNT_CURRENCY);
   if(StringLen(moneda)!=3) return false;
   string extra=",\"schema\":\"vrm-1.02\",\"from\":"+(string)((long)desde)+",\"until\":"+(string)((long)hasta)
      +",\"server_time\":"+(string)((long)servidor)+",\"currency\":"+DTexto(moneda)
      +",\"hedge\":"+B(AccountInfoInteger(ACCOUNT_MARGIN_MODE)==ACCOUNT_MARGIN_MODE_RETAIL_HEDGING)
      +",\"n_deals\":"+(string)nd+",\"n_orders\":"+(string)no+",\"deals\":["+deals+"],\"history_orders\":["+ordenes+"],\"open\":["+abiertas+"]";
   if(StringLen(extra)>132000) return false;
   if(!Emitir("history",extra,true,DPermisos())) return false;
   DiarioAviso("Diario  /  MT5 "+TimeToString(desde,TIME_DATE)+"  /  "+(string)nd+" ejecuciones emitidas",false);
   return true;
}
void DTrabajar()
{
   bool online=Conectado();
   if(!online)
   {
      diarioConexion=false;
      DiarioAviso("Diario  /  sin conexion. Recuperacion al reconectar",true);
      return;
   }
   if(!diarioConexion)
   {
      long ahoraServidor=(long)TimeCurrent();
      if(ahoraServidor<=0) return;
      DIARIO_BASE=(datetime)(ahoraServidor-ahoraServidor%86400-(DiasDiario-1)*86400);
      diarioConexion=true;
      diarioPorLeer=true;
      diarioHoy=0;
      diarioSiguiente=0;
      diarioControl=GetTickCount64()+12000;
   }
   if(diarioControl>0 && GetTickCount64()>=diarioControl)
   {
      diarioControl=0;
      diarioPorLeer=true;
      diarioSiguiente=DIARIO_BASE;
   }
   if(GetTickCount64()<diarioTurno || pendiente) return;
   datetime ahora=TimeCurrent();
   if(ahora<DIARIO_BASE) return;
   datetime dia=(datetime)((long)ahora-(long)ahora%86400);
   if(diarioHoy!=dia)
   {
      diarioPorLeer=true;
      if(diarioHoy==0) diarioSiguiente=DIARIO_BASE;
      else if(diarioSiguiente==0) diarioSiguiente=diarioHoy;
      diarioHoy=dia;
   }
   if(!diarioPorLeer && (diarioSiguiente==0 || diarioSiguiente>=dia)) return;
   bool vivo=diarioPorLeer;
   datetime desde=vivo ? dia : diarioSiguiente;
   datetime hasta=(datetime)((long)desde+86399);
   diarioTurno=GetTickCount64()+1000;
   if(!DHistoria(desde,hasta,ahora))
   {
      diarioTurno=GetTickCount64()+15000;
      DiarioAviso("Diario  /  historial incompleto. Revisar Expertos",true);
      if(diarioError==0 || GetTickCount64()-diarioError>60000)
      {
         Print("VRM diario. No se pudo obtener el dia completo ",TimeToString(desde,TIME_DATE)," error=",GetLastError());
         diarioError=GetTickCount64();
      }
      return;
   }
   if(vivo) diarioPorLeer=false;
   else diarioSiguiente=(datetime)((long)desde+86400);
}

// Árbol de píxeles. Visible solo en el espacio libre del panel, sin acciones.
void Arbol()
{
   if(ChartGetInteger(0,CHART_WIDTH_IN_PIXELS)<578 || TerminalInfoInteger(TERMINAL_SCREEN_DPI)>144) return;
   string filas[]={
      "........*........",
      ".......***.......",
      "........*........",
      "........L........",
      ".......LLM.......",
      "......LLMMD......",
      ".....LLMMDDD.....",
      ".......LMD.......",
      "......LLMMD......",
      ".....LLMMMDD.....",
      "....LLMMMDDDD....",
      "...LLMMMDDDDDD...",
      "......LMMDD......",
      ".....LLMMMDD.....",
      "....LLMMMDDDD....",
      "...LLMMMMDDDDD...",
      "..LLMMMDDDDDDDD..",
      ".LMMMDDDDDDDDDDD.",
      ".......TTB.......",
      ".......TTB.......",
      ".....BBBBBBB....."
   };
   color tintas[]={C'255,211,113',C'113,239,188',C'32,192,137',C'13,123,100',C'213,155,94',C'132,90,66'};
   const int paso=5;
   for(int y=0;y<ArraySize(filas);y++)
   {
      int x=0;
      while(x<StringLen(filas[y]))
      {
         int inicio=x;
         string tono=StringSubstr(filas[y],x,1);
         do { x++; } while(x<StringLen(filas[y]) && StringSubstr(filas[y],x,1)==tono);
         int k=StringFind("*LMDTB",tono);
         if(k<0) continue;
         string obj=UI+"tree."+(string)y+"."+(string)inicio;
         if(!ObjectCreate(0,obj,OBJ_RECTANGLE_LABEL,0,0,0)) continue;
         ObjectSetInteger(0,obj,OBJPROP_XDISTANCE,458+paso*inicio);
         ObjectSetInteger(0,obj,OBJPROP_YDISTANCE,81+paso*y);
         ObjectSetInteger(0,obj,OBJPROP_XSIZE,paso*(x-inicio));
         ObjectSetInteger(0,obj,OBJPROP_YSIZE,paso);
         ObjectSetInteger(0,obj,OBJPROP_BORDER_TYPE,BORDER_FLAT);
         ObjectSetInteger(0,obj,OBJPROP_BGCOLOR,tintas[k]);
         ObjectSetInteger(0,obj,OBJPROP_COLOR,tintas[k]);
         ObjectSetInteger(0,obj,OBJPROP_SELECTABLE,false);
         ObjectSetInteger(0,obj,OBJPROP_HIDDEN,true);
         ObjectSetString(0,obj,OBJPROP_TOOLTIP,"\n");
      }
   }
}
void Panel()
{
   ObjectsDeleteAll(0,UI);
   string bg=UI+"back";
   ObjectCreate(0,bg,OBJ_RECTANGLE_LABEL,0,0,0);
   ObjectSetInteger(0,bg,OBJPROP_XDISTANCE,10);
   ObjectSetInteger(0,bg,OBJPROP_YDISTANCE,23);
   ObjectSetInteger(0,bg,OBJPROP_XSIZE,568);
   ObjectSetInteger(0,bg,OBJPROP_YSIZE,288);
   ObjectSetInteger(0,bg,OBJPROP_BGCOLOR,C'17,30,44');
   ObjectSetInteger(0,bg,OBJPROP_BORDER_TYPE,BORDER_FLAT);
   ObjectSetInteger(0,bg,OBJPROP_COLOR,clrSlateGray);
   int n=0,armadas=0;
   for(int k=0;k<16;k++) if(lista[k].d.id!="") { n++; if(lista[k].armado) armadas++; }
   Etiqueta("titulo","VIDAR 1.02   /   DEMO   #"+(string)CUENTA+"     "+(string)armadas+" armadas de "+(string)n,33,clrWhite,11);
   string estadoPermisos=Permisos() ? "Confirmacion individual de SL/TP" : "Gestion bloqueada o sin conexion";
   if(!GestionDemo) estadoPermisos="Solo lectura   /   Gestion demo desactivada";
   Etiqueta("estado",estadoPermisos,58,Permisos() || !GestionDemo ? clrAquamarine : clrOrange);
   if(elegido>=0)
   {
      int i=elegido;
      string id=lista[i].d.id;
      string etiqueta=lista[i].armado ? "ARMADA" : (revision==i ? "CONFIRMAR" : "PROPUESTA");
      Etiqueta("ticket",etiqueta+"     "+(lista[i].d.posicion ? "Posicion" : "Pendiente")+" #"+(string)lista[i].d.ticket+"   "+lista[i].d.simbolo,82,clrWhite,11);
      Etiqueta("condicion",Cuando(lista[i].d)+"    /    una vez",108,clrGold,11);
      string valores[];
      if(StringSplit(lista[i].valores,'|',valores)==4)
      {
         Etiqueta("sl","SL    "+valores[0]+"   ->   "+valores[2]+(lista[i].d.sl=="-" ? "     (conservar)" : ""),133,clrLightSalmon);
         Etiqueta("tp","TP    "+valores[1]+"   ->   "+valores[3]+(lista[i].d.tp=="-" ? "     (conservar)" : ""),154,clrAquamarine);
      }
      Etiqueta("id","ID  "+id,176,clrSilver,9);
      Boton(id+"_next","Siguiente",23,108,clrDarkSlateGray);
      Boton(id+"_cancel",lista[i].armado ? "Desarmar" : "Descartar",139,126,clrMaroon);
      if(GestionDemo && !lista[i].armado)
      {
         if(revision==i) Boton(id+"_yes",lista[i].d.condicion=="NOW" ? "SI, CAMBIAR AHORA" : "SI, ARMAR UNA VEZ",274,270,clrDarkGreen);
         else Boton(id+"_review","Revisar niveles",274,270,clrSteelBlue);
      }
   }
   else
   {
      Etiqueta("libre","Sin propuestas pendientes.",101,clrWhite,12);
      Etiqueta("limite","No se abren ni cierran operaciones.",137,clrSilver);
      Arbol();
   }
   Etiqueta("nota",nota,201,clrLightSteelBlue,9);
   Etiqueta("diario",diarioMensaje,282,diarioRojo ? clrOrange : clrAquamarine,9);
   ChartRedraw();
}
void Terminar(int i,string resultado,string detalle)
{
   string id=lista[i].d.id;
   if(GlobalVariableCheck(lista[i].clave)) { GlobalVariableDel(lista[i].clave); GlobalVariablesFlush(); }
   if(FileIsExist(R(id)+".plan")) FileMove(R(id)+".plan",0,R(id)+".spent",0);
   Recibo(id,resultado,detalle);
   nota="#"+(string)lista[i].d.ticket+"   "+resultado+"   /   "+StringSubstr(id,0,8);
   lista[i].d.id=""; lista[i].armado=false;
   if(revision==i) revision=-1;
   if(elegido==i) elegido=Siguiente(i);
   Panel();
}
void Intentar(int i)
{
   if(!Autorizado(i)) { Terminar(i,"MISSING_APPROVAL",lista[i].valores); return; }
   if(!Conectado()) return;
   Datos d=lista[i].d;
   Reglas g={};
   if(!Mercado(d.simbolo,g) || !Cumple(d,g))
   {
      if(d.condicion=="NOW") Terminar(i,"NO_FRESH_QUOTE",lista[i].valores);
      return;
   }
   Foto a={};
   if(!Leer(d,a) || BaseFoto(a)!=lista[i].foto) { Terminar(i,"STALE_TARGET",lista[i].valores); return; }
   double sl=0,tp=0;
   string v=Validar(a,g,d,sl,tp);
   if(v!="OK") { Terminar(i,v,lista[i].valores); return; }
   if(!Permisos() || lista[i].valores!=Valores(a,sl,tp,g.digitos))
      { Terminar(i,"BLOCKED_OR_CHANGED",lista[i].valores); return; }
   if(!Consumir(i)) { Terminar(i,"RESERVATION_FAILED",lista[i].valores); return; }
   string detalle=lista[i].valores;
   string resultado=Ejecutar(d,a,g,sl,tp,detalle);
   Terminar(i,resultado,detalle);
}
void Aceptar(int i)
{
   revision=-1;
   if(lista[i].armado) return;
   if(!Permisos()) { nota="Comprueba los permisos y la conexion."; Panel(); return; }
   Datos d=lista[i].d;
   Foto a={};
   if(!Leer(d,a) || BaseFoto(a)!=lista[i].foto || LeerArchivo(R(d.id)+".plan")!=lista[i].original)
      { Terminar(i,"STALE_TARGET",lista[i].valores); return; }
   Reglas g={};
   double sl=0,tp=0;
   bool futuro=d.condicion!="NOW";
   if(!Mercado(d.simbolo,g) || !CondicionValida(d,g)) { nota="Se necesita una cotizacion reciente."; Panel(); return; }
   if(d.origenBE!="")
   {
      ulong unico=0;
      if(TicketUnico(d.simbolo,unico)!="OK" || unico!=d.ticket || a.precio!=StringToDouble(d.sl))
         { Terminar(i,"BE_STALE_PREVIEW",lista[i].valores); return; }
   }
   if(futuro && Cumple(d,g)) { nota="El umbral ya se cumple. Revisa antes de armar."; Panel(); return; }
   string v=Validar(a,g,d,sl,tp,futuro);
   if(v!="OK" || Valores(a,sl,tp,g.digitos)!=lista[i].valores) { nota="Revisa los niveles. "+v; Panel(); return; }
   if(GlobalVariableSet(lista[i].clave,1.0)==0) { nota="No se pudo guardar la autorizacion."; Panel(); return; }
   GlobalVariablesFlush();
   lista[i].armado=true;
   if(!futuro) { Intentar(i); if(lista[i].armado) Terminar(i,"INTERRUPTED",lista[i].valores); return; }
   if(!Recibo(d.id,"ARMED",lista[i].valores)) { Terminar(i,"RECEIPT_FAILED",lista[i].valores); return; }
   nota="Autorizada una vez. Sin vencimiento por tiempo.";
   Panel();
}
void OnChartEvent(const int evento,const long &l,const double &valor,const string &obj)
{
   if(evento!=CHARTEVENT_OBJECT_CLICK || elegido<0 || !Identidad()) return;
   int i=elegido;
   string raiz=UI+lista[i].d.id;
   if(obj==raiz+"_next") { revision=-1; elegido=Siguiente(i); nota="Revisa el ticket y los niveles."; Panel(); }
   else if(obj==raiz+"_cancel") Terminar(i,"CANCELLED_BY_USER",lista[i].valores);
   else if(obj==raiz+"_review" && !lista[i].armado)
      { revision=i; nota="Comprueba cuenta, ticket, condicion, SL y TP."; Panel(); }
   else if(obj==raiz+"_yes" && revision==i && !lista[i].armado) Aceptar(i);
}
// Comprobación local de PING. Solo memoria. No toca tickets ni envía solicitudes.
bool PruebaInterna()
{
   if(StringLen(Huella("VRM1"))!=44) return false;
   Foto a={};
   a.posicion=true; a.simbolo="TEST"; a.ticket=123; a.lado=POSITION_TYPE_BUY;
   a.sl=95; a.tp=112; a.precio=101; a.volumen=1;
   Datos d={};
   d.posicion=true; d.ticket=123; d.simbolo="TEST"; d.sl="101"; d.tp="-"; d.condicion="BID_GE"; d.umbral="105";
   Reglas g={};
   g.bid=100; g.ask=100.10; g.digitos=2; g.paso=0.01; g.distancia=0.10;
   double sl=0,tp=0;
   if(Cumple(d,g) || Validar(a,g,d,sl,tp,true)!="OK" || Validar(a,g,d,sl,tp)=="OK") return false;
   g.bid=105; g.ask=105.1;
   if(!Cumple(d,g) || Validar(a,g,d,sl,tp)!="OK" || sl!=101 || tp!=112) return false;
   MqlTradeRequest q={};
   Construir(a,sl,tp,q);
   if(!Limitado(a,sl,tp,q)) return false;
   a.posicion=false; a.lado=ORDER_TYPE_BUY_LIMIT; a.precio=102;
   Construir(a,sl,tp,q);
   if(!Limitado(a,sl,tp,q)) return false;
   q.price=103;
   return !Limitado(a,sl,tp,q);
}
void Atender()
{
   string entrada=BASE+"request.txt";
   if(!FileIsExist(entrada)) return;
   string s=LeerArchivo(entrada);
   string p[];
   int campos=StringSplit(s,'|',p);
   if((campos!=13 && (campos!=14 || p[5]!="BE_PROPOSE")) || !Permitido(p[2],"abcdef0123456789",24,24)) return;
   string id=p[2];
   if(!FileMove(entrada,0,R(id)+".used",0)) return;
   if(p[0]!="VRM1" || p[1]!=sesion || p[3]!=(string)CUENTA || p[4]!=SERVIDOR || !Conectado())
      { Recibo(id,"INVALID_SESSION"); return; }
   if((p[5]=="PROPOSE" || p[5]=="BE_PROPOSE") && !GestionDemo)
      { Recibo(id,"READ_ONLY"); return; }
   if(p[5]=="BE_REVIEW")
   {
      Datos borrador={};
      Foto posicion={};
      string vista="";
      if(p[6]!="P" || p[7]!="-" || p[9]!="-" || p[10]!="-" || p[11]!="AUTO") { Recibo(id,"INVALID"); return; }
      string codigo=ResolverBE(p[8],p[12],borrador,posicion,vista);
      Recibo(id,codigo,vista);
      return;
   }
   if(p[5]=="PING") { if(PruebaInterna()) Recibo(id,"PONG",Indicadores()); else Recibo(id,"SELFTEST_FAILED"); return; }
   Datos d={};
   if(!Analizar(s,d,false)) { Recibo(id,"INVALID"); return; }
   string detalle="";
   string resultado=Agregar(s,d,detalle);
   if(!Recibo(id,resultado,detalle)) Print("VRM error de escritura");
   nota="#"+(string)d.ticket+"   "+resultado;
   Panel();
}
bool restaurado=false;
void Restaurar()
{
   string nombre;
   long busqueda=FileFindFirst(BASE+"*.plan",nombre);
   if(busqueda!=INVALID_HANDLE)
   {
      do
      {
         string todo=LeerArchivo(nombre);
         int corte=StringLen(todo)-45;
         if(corte<=0 || StringSubstr(todo,corte,1)!="|") continue;
         string linea=StringSubstr(todo,0,corte);
         string previa=StringSubstr(todo,corte+1);
         Datos d={};
         if(!Analizar(linea,d,true) || d.tipo!="PROPOSE" || nombre!=R(d.id)+".plan"
            || FileIsExist(R(d.id)+".spent") || LeerArchivo(R(d.id)+".used")!=linea) continue;
         string detalle="";
         string res=Agregar(linea,d,detalle,previa);
         if(res!="ARMED" && res!="AWAITING_OPERATOR")
         {
            GlobalVariableDel("VRMD102."+Huella(todo));
            GlobalVariablesFlush();
            FileMove(nombre,0,R(d.id)+".spent",0);
         }
         Recibo(d.id,res,detalle);
      } while(FileFindNext(busqueda,nombre));
      FileFindClose(busqueda);
   }
   restaurado=true;
   Panel();
}
void RevisarObjetivos()
{
   if(!Conectado()) return;
   revisar=false;
   for(int i=0;i<16;i++)
   {
      if(lista[i].d.id=="") continue;
      Foto a={};
      if(!Leer(lista[i].d,a) || BaseFoto(a)!=lista[i].foto) Terminar(i,"STALE_TARGET",lista[i].valores);
   }
}
void Evaluar()
{
   if(!GestionDemo || !Conectado() || !restaurado) return;
   if(revisar) RevisarObjetivos();
   for(int i=0;i<16;i++) if(lista[i].d.id!="" && lista[i].armado) Intentar(i);
}
int OnInit()
{
   if(CUENTA<=0 || DiasDiario<1 || DiasDiario>31
      || !Permitido(SERVIDOR,"ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789._-+#() ",1,60))
   {
      Print("Vidar DEMO: revisa CUENTA, SERVIDOR y DiasDiario (1 a 31).");
      return INIT_PARAMETERS_INCORRECT;
   }
   if(!Conectado() || TimeCurrent()<=0)
   {
      Print("Vidar DEMO: inicia sesion en la cuenta demo indicada y espera la conexion.");
      return INIT_FAILED;
   }
   BASE="VRM_Demo102_"+(string)CUENTA+"_"+SERVIDOR+"_";
   FICHERO=BASE+"diario.jsonl";
   bloqueo=FileOpen(BASE+"lock",FILE_READ|FILE_WRITE|FILE_BIN);
   if(bloqueo==INVALID_HANDLE) { Print("VRM ya activo o bloqueo no disponible."); return INIT_FAILED; }
   sesion=(string)ChartID()+"-"+(string)GetTickCount64()+"-"+(string)((long)TimeGMT());
   if(!EventSetMillisecondTimer(250)) return INIT_FAILED;
   Estado("READY");
   Panel();
   return INIT_SUCCEEDED;
}
void OnTrade() { revisar=true; pendiente=true; diarioPorLeer=true; }
void OnTick() { Evaluar(); }
void OnTimer()
{
   if(!Identidad()) { ExpertRemove(); return; }
   static int ultimaGestion=-1;
   int activa=(int)Permisos();
   if(activa!=ultimaGestion) { ultimaGestion=activa; Panel(); }
   if(GetTickCount64()-pulso>=10000) Estado("READY");
   if(!Conectado()) revisar=true;
   else
   {
      if(!restaurado && GestionDemo) Restaurar();
      Atender();
      Evaluar();
   }
   DExposicion();
   DTrabajar();
}
void OnDeinit(const int motivo)
{
   EventKillTimer();
   if(bloqueo!=INVALID_HANDLE)
   {
      if(secuencia>0 && Cuenta()) Emitir("stop",",\"reason\":"+(string)motivo,EnLinea(),DPermisos());
      Estado("STOP"); ObjectsDeleteAll(0,UI); ChartRedraw();
      FileClose(bloqueo); bloqueo=INVALID_HANDLE;
   }
}
