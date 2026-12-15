export type ProtocolEnvelope = HostServiceRequest | HostServiceResponse;
export type HostServiceRequest =
  | {
      service: "content.readRange";
      reference: ContentHandle;
      offset: number;
      length: number;
    }
  | {
      service: "content.begin";
      length: number;
      revision: Version;
      source?: ContentHandle;
    }
  | {
      service: "content.append";
      uploadID: Identity;
      offset: number;
      bytes: ServiceChunk;
    }
  | {
      service: "content.commit";
      uploadID: Identity;
    }
  | {
      service: "http";
      url: string;
      method: "GET" | "HEAD" | "POST" | "PUT" | "PATCH" | "DELETE";
      /**
       * @maxItems 16
       */
      headers: ServiceHeader[];
      body?: ContentHandle;
      childID?: Identity;
    }
  | {
      service: "checkCancelled";
    };
export type Identity = string;
export type Version = string;
export type ServiceChunk = string;
export type HostServiceResponse =
  | {
      status: "ok";
      service: "content.readRange";
      bytes: ServiceChunk;
      totalBytes: number;
    }
  | {
      status: "ok";
      service: "content.begin";
      uploadID: Identity;
    }
  | {
      status: "ok";
      service: "content.append";
    }
  | {
      status: "ok";
      service: "content.commit";
      reference: ContentHandle;
    }
  | {
      status: "ok";
      service: "http";
      result: "response" | "rejected" | "cancelled" | "timedOut" | "failed";
      sendState: "notStarted" | "possiblySent";
      httpStatus?: number;
      /**
       * @maxItems 16
       */
      headers: ServiceResponseHeader[];
      body?: ContentHandle;
      writeBinding?: WriteBinding;
    }
  | {
      status: "ok";
      service: "checkCancelled";
    }
  | {
      status: "error";
      code: "invalid-input" | "unauthorized" | "cancelled" | "expired" | "budget" | "unavailable";
    };
export type Digest = string;

export interface ContentHandle {
  handle: Identity;
  digest: string;
  revision: Version;
}
export interface ServiceHeader {
  name: string;
  value: string;
}
export interface ServiceResponseHeader {
  name: "content-type" | "etag" | "last-modified" | "retry-after" | "x-operation-id";
  value: string;
}
export interface WriteBinding {
  bindingID: Identity;
  childID: Identity;
  planDigest: Digest;
  resolvedParameterDigest: Digest;
}
